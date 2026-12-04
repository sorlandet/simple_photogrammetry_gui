#!/bin/bash
# Builds the helper programs simple_photogrammetry_gui runs on macOS and links
# them into ~/Library/Application Support/simple_photogrammetry_gui/bin, the
# last place the app looks (see lib/utils/tool_directory.dart). The layout matches the Linux
# packages in nix/package.nix: OpenMVS programs in OpenMVS/, Brush in brush/.
#
# Usage: bash macos_compilation_scripts/build_tools.sh
# Re-running reuses the existing clones and build folders.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TOOL_DIR="${SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY:-$HOME/Library/Application Support/simple_photogrammetry_gui/bin}"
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
install -m 644 "$REPO_DIR/python/turntable_masks.py" \
  "$REPO_DIR/python/turntable_poses.py" "$TOOL_DIR/"
cd "$WORK_DIR"

echo "=== 1/7 Homebrew packages and COLMAP ==="
# COLMAP on macOS runs on the CPU; there is no CUDA build. vcpkg builds GMP
# and MPFR (for CGAL in OpenMVS) with autotools, hence the last four.
HOMEBREW_NO_INSTALL_CLEANUP=1 brew install cmake ninja colmap pcl libpng jpeg-turbo libtiff tbb libomp \
  autoconf autoconf-archive automake libtool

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

echo "=== 2/7 fast_downscaler ==="
cmake -S "$REPO_DIR/CPP/ImageDownscaler" -B "$WORK_DIR/fast_downscaler" -DCMAKE_BUILD_TYPE=Release
cmake --build "$WORK_DIR/fast_downscaler" -j "$JOBS"
ln -sf "$WORK_DIR/fast_downscaler/fast_downscaler" "$TOOL_DIR/fast_downscaler"

cmake -S "$REPO_DIR/CPP/PclDepthEdges" -B "$WORK_DIR/pcl_depth_edges" -DCMAKE_BUILD_TYPE=Release
cmake --build "$WORK_DIR/pcl_depth_edges" -j "$JOBS"
for tool in pcl_depth_edges pcl_depth_triangles; do
  ln -sf "$WORK_DIR/pcl_depth_edges/$tool" "$TOOL_DIR/$tool"
done

echo "=== 3/7 PoissonRecon and SurfaceTrimmer ==="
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

echo "=== 4/7 OpenMVS ==="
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
# files, so the build folder sits outside the source tree. OpenMVS's programs
# load its own libraries (libMVS.dylib, ...) through @rpath, which the install
# step leaves empty; point it at the installed libraries.
cmake -S openMVS -B openMVS-build -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$WORK_DIR/vcpkg/scripts/buildsystems/vcpkg.cmake" \
  -DVCPKG_TARGET_TRIPLET="$VCPKG_TRIPLET" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$WORK_DIR/install" \
  -DCMAKE_INSTALL_RPATH="$WORK_DIR/install/lib/OpenMVS" \
  -DOpenMVS_USE_CUDA=OFF \
  -DOpenMVS_USE_PYTHON=OFF \
  -DOpenMVS_BUILD_VIEWER=OFF
cmake --build openMVS-build -j "$JOBS"
cmake --install openMVS-build
for program in InterfaceCOLMAP DensifyPointCloud ReconstructMesh; do
  ln -sf "$WORK_DIR/install/bin/OpenMVS/$program" "$TOOL_DIR/OpenMVS/$program"
done

echo "=== 5/7 texrecon (mvs-texturing) ==="
clone_at https://github.com/nmoehrle/mvs-texturing.git mvs-texturing "$MVS_TEXTURING_REV"
# Same change as nix/mvs-texturing.nix: -march=native ties the build to one CPU.
# -mfpmath=sse exists only for Intel/AMD CPUs; clang rejects it on Apple Silicon.
sed -i '' -e 's/ -march=native//' -e 's/ -mfpmath=sse//' mvs-texturing/CMakeLists.txt
# The build downloads Eigen 3.3.2, whose Transpositions.h current clang
# rejects. nix/mvs-texturing.nix uses Eigen 3.4 instead; so does this build.
sed -i '' \
  -e 's#archive/3.3.2/eigen-3.3.2.tar.gz#archive/3.4.0/eigen-3.4.0.tar.gz#' \
  -e 's#URL_MD5 *02edfeec591ae09848223d622700a10b#URL_HASH SHA256=8586084f71f9bde545ee7fa6d00288b264a2b7ac3607b974e54d13e7162c1c72#' \
  mvs-texturing/elibs/CMakeLists.txt
# MVE, which this build downloads, dates from 2017: its endianness check knows
# only PowerPC and Intel Macs and stops with an #error on Apple Silicon. Every
# Mac it runs on now is little-endian, so define the result for MVE's Makefiles
# (CPPFLAGS) and for texrecon itself, which includes the same header.
# texrecon.cpp also includes <omp.h> unconditionally, and Apple's clang has no
# OpenMP of its own: Homebrew's keg-only libomp supplies the header and the
# runtime, which also lets texrecon's parallel loops use every core.
LIBOMP="$BREW_PREFIX/opt/libomp"
cmake -S mvs-texturing -B mvs-texturing/build -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_CXX_FLAGS="-DHOST_BYTEORDER_LE -Xpreprocessor -fopenmp -I$LIBOMP/include" \
  -DCMAKE_EXE_LINKER_FLAGS="-L$LIBOMP/lib -lomp"
# MVE also compiles with -msse2 -msse3 -msse4 -mpopcnt. Its Makefile sets
# CXXINTRINSICS only when unset, so an empty value drops them.
with_brew_paths env CXXINTRINSICS= CPPFLAGS=-DHOST_BYTEORDER_LE \
  cmake --build mvs-texturing/build -j "$JOBS"
ln -sf "$WORK_DIR/mvs-texturing/build/apps/texrecon/texrecon" "$TOOL_DIR/texrecon"

echo "=== 6/7 decimateMesh (PyMeshLab) ==="
python3 -m venv "$WORK_DIR/venv"
"$WORK_DIR/venv/bin/pip" install --upgrade pymeshlab
install -m 644 "$REPO_DIR/python/decimateMesh.py" "$WORK_DIR/decimateMesh.py"
cat > "$TOOL_DIR/decimateMesh" <<EOF
#!/bin/sh
exec "$WORK_DIR/venv/bin/python" "$WORK_DIR/decimateMesh.py" "\$@"
EOF
chmod +x "$TOOL_DIR/decimateMesh"

echo "=== 7/7 Brush (Gaussian splatting) ==="
# The same Brush release the app downloads on Windows; on macOS it trains on the
# GPU through Metal. Brush only publishes a macOS build for Apple Silicon.
BRUSH_ARCHIVE=brush-app-aarch64-apple-darwin.tar.xz
BRUSH_SHA256=65b2631398c839be3c1d4d7160fe2326389dec87830aac0710985e6690a1048c
if [ -x "$TOOL_DIR/brush/brush_app" ]; then
  echo "Brush already installed"
elif [ "$(uname -m)" = arm64 ]; then
  curl -fL -o "$BRUSH_ARCHIVE" \
    "https://github.com/ArthurBrussee/brush/releases/download/v0.3.0/$BRUSH_ARCHIVE"
  echo "$BRUSH_SHA256  $BRUSH_ARCHIVE" | shasum -a 256 -c -
  tar -xJf "$BRUSH_ARCHIVE" -C "$TOOL_DIR/brush" --strip-components 1 \
    brush-app-aarch64-apple-darwin/brush_app
else
  echo "Brush has no Intel macOS build; Gaussian splatting is unavailable here."
fi

echo
echo "Done. Helper programs are in: $TOOL_DIR"
