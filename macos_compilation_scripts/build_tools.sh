#!/bin/bash
# Builds the helper programs simple_photogrammetry_gui runs on macOS and links
# them into the folder the app reads (see _getAppDir in
# lib/scanningScreen/scanningScreenModel.dart). The layout matches the Linux
# packages in nix/package.nix: OpenMVS programs in OpenMVS/, Brush in brush/.
#
# Usage: bash macos_compilation_scripts/build_tools.sh
# Re-running reuses the existing clones and build folders.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TOOL_DIR="$HOME/Library/Application Support/simple_photogrammetry_gui/bin"
WORK_DIR="${WORK_DIR:-$HOME/Library/Caches/simple_photogrammetry_gui}"
JOBS="$(sysctl -n hw.ncpu)"

# Same revisions as flake.nix, so macOS compiles the sources the Linux package uses.
MVS_TEXTURING_REV=f3374298ac959cb5afe47a14e4d35d2ac7fbdbb1
POISSON_RECON_REV=262b0f539d404057d1f36e1adc07fc9388678899

# clone_at <url> <dir> <revision>
clone_at() {
  if [ ! -d "$2" ]; then
    git clone "$1" "$2"
  fi
  git -C "$2" checkout --quiet "$3"
}

mkdir -p "$TOOL_DIR/OpenMVS" "$TOOL_DIR/brush" "$WORK_DIR"
cd "$WORK_DIR"

echo "=== 1/6 Homebrew packages and COLMAP ==="
# COLMAP on macOS runs on the CPU; there is no CUDA build.
brew install cmake ninja colmap libpng jpeg-turbo libtiff tbb libomp

BREW_PREFIX="$(brew --prefix)"

# Apple's clang does not search Homebrew's folders on its own. Only the Makefile
# builds (PoissonRecon, and MVE inside mvs-texturing) get these: exported for
# everything, they would put Homebrew's headers ahead of vcpkg's in OpenMVS.
with_brew_paths() {
  CPATH="$BREW_PREFIX/include" LIBRARY_PATH="$BREW_PREFIX/lib" "$@"
}

# CMake 4 refuses projects that declare a minimum version below 3.5. As an
# environment variable this also reaches the nested builds mvs-texturing starts.
export CMAKE_POLICY_VERSION_MINIMUM=3.5

ln -sf "$BREW_PREFIX/bin/colmap" "$TOOL_DIR/colmap"

echo "=== 2/6 fast_downscaler ==="
cmake -S "$REPO_DIR/CPP/ImageDownscaler" -B "$WORK_DIR/fast_downscaler" -DCMAKE_BUILD_TYPE=Release
cmake --build "$WORK_DIR/fast_downscaler" -j "$JOBS"
ln -sf "$WORK_DIR/fast_downscaler/fast_downscaler" "$TOOL_DIR/fast_downscaler"

echo "=== 3/6 PoissonRecon and SurfaceTrimmer ==="
clone_at https://github.com/mkazhdan/PoissonRecon.git PoissonRecon "$POISSON_RECON_REV"
# The bundled libpng treats TARGET_OS_MAC, which every modern macOS compile
# defines, as classic Mac OS and includes the long-gone <fp.h>. The programs
# link Homebrew's libpng, but the build compiles the bundled copy anyway.
sed -i '' 's/ || defined(TARGET_OS_MAC)//' PoissonRecon/PNG/pngconf.h
# The default compiler setting (gcc) adds -fopenmp, which Apple's clang rejects.
with_brew_paths make -C PoissonRecon -j "$JOBS" COMPILER=clang poissonrecon surfacetrimmer
# On macOS the default threading mode (--parallel 0, "async") aborts with
# "Failed to close loop" from depth 7 up, so the pipeline's depths 10-12 always
# fail. Single-threaded mode builds the mesh, so the app gets a launcher that
# adds it. Remove first: writing through an old symlink would replace the binary.
rm -f "$TOOL_DIR/PoissonRecon"
cat > "$TOOL_DIR/PoissonRecon" <<EOF
#!/bin/sh
exec "$WORK_DIR/PoissonRecon/Bin/Linux/PoissonRecon" --parallel 1 "\$@"
EOF
chmod +x "$TOOL_DIR/PoissonRecon"
ln -sf "$WORK_DIR/PoissonRecon/Bin/Linux/SurfaceTrimmer" "$TOOL_DIR/SurfaceTrimmer"

echo "=== 4/6 OpenMVS ==="
if [ ! -d openMVS ]; then
  git clone --recurse-submodules https://github.com/cdcseacave/openMVS.git
fi
# OpenMVS gets its dependencies through vcpkg, as in
# linux_compilation_scripts_wip/compile_dependecies.sh. Its vcpkg.json asks for
# OpenCV 4 (Homebrew ships 5) and libraries Homebrew lacks (TinyEXIF, TinyNPY),
# and openMVS/ports supplies halfmesh and poselib. All are compiled once, here.
if [ ! -d vcpkg ]; then
  git clone https://github.com/microsoft/vcpkg.git
fi
if [ ! -x vcpkg/vcpkg ]; then
  ./vcpkg/bootstrap-vcpkg.sh -disableMetrics
fi
# The -release triplets skip vcpkg's debug builds, which halves the build time.
if [ "$(uname -m)" = arm64 ]; then
  VCPKG_TRIPLET=arm64-osx-release
else
  VCPKG_TRIPLET=x64-osx-release
fi
# On macOS OpenMVS enables its Metal backend by itself (GPU DensifyPointCloud),
# finds Homebrew's libomp, and turns SSE off on Apple Silicon. The pipeline uses
# neither the viewer nor the Python bindings. openMVS/build holds CMake helper
# files, so the build folder sits outside the source tree.
cmake -S openMVS -B openMVS-build -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$WORK_DIR/vcpkg/scripts/buildsystems/vcpkg.cmake" \
  -DVCPKG_TARGET_TRIPLET="$VCPKG_TRIPLET" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$WORK_DIR/install" \
  -DOpenMVS_USE_CUDA=OFF \
  -DOpenMVS_USE_PYTHON=OFF \
  -DOpenMVS_BUILD_VIEWER=OFF
cmake --build openMVS-build -j "$JOBS"
cmake --install openMVS-build
for program in InterfaceCOLMAP DensifyPointCloud ReconstructMesh; do
  ln -sf "$WORK_DIR/install/bin/OpenMVS/$program" "$TOOL_DIR/OpenMVS/$program"
done

echo "=== 5/6 texrecon (mvs-texturing) ==="
clone_at https://github.com/nmoehrle/mvs-texturing.git mvs-texturing "$MVS_TEXTURING_REV"
# Same change as nix/mvs-texturing.nix: -march=native ties the build to one CPU.
# -mfpmath=sse exists only for Intel/AMD CPUs; clang rejects it on Apple Silicon.
sed -i '' -e 's/ -march=native//' -e 's/ -mfpmath=sse//' mvs-texturing/CMakeLists.txt
cmake -S mvs-texturing -B mvs-texturing/build -DCMAKE_BUILD_TYPE=Release
# MVE, which this build downloads, compiles with -msse2 -msse3 -msse4 -mpopcnt.
# Its Makefile sets CXXINTRINSICS only when unset, so an empty value drops them.
with_brew_paths env CXXINTRINSICS= cmake --build mvs-texturing/build -j "$JOBS"
ln -sf "$WORK_DIR/mvs-texturing/build/apps/texrecon/texrecon" "$TOOL_DIR/texrecon"

echo "=== 6/6 decimateMesh (PyMeshLab) ==="
python3 -m venv "$WORK_DIR/venv"
"$WORK_DIR/venv/bin/pip" install --upgrade pymeshlab
install -m 644 "$REPO_DIR/python/decimateMesh.py" "$WORK_DIR/decimateMesh.py"
cat > "$TOOL_DIR/decimateMesh" <<EOF
#!/bin/sh
exec "$WORK_DIR/venv/bin/python" "$WORK_DIR/decimateMesh.py" "\$@"
EOF
chmod +x "$TOOL_DIR/decimateMesh"

if [ ! -x "$TOOL_DIR/brush/brush_app" ]; then
  echo
  echo "Gaussian splatting also needs Brush. Download the macOS build from"
  echo "https://github.com/ArthurBrussee/brush/releases and save the program as:"
  echo "  $TOOL_DIR/brush/brush_app"
fi

echo
echo "Done. Helper programs are in: $TOOL_DIR"
