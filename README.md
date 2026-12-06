# simple_photogrammetry_gui

## Usage:

Windows Users: You will be prompted to download missing dependencies, click **Install (Cuda)** if you have an Nvidia GPU, and if not, click **Install (No Cuda)**.

Linux Users: All dependencies are packaged in the .AppImage - so this step does not apply

macOS Users: Build the helper programs first, as described under [macOS](#macos). If any are missing, the app lists them and shows the command that builds them.

Click **New project**, enter a name and a description, and choose the folder of source photos. The app creates the project in Documents and copies the photos into it. **Open folder** opens a project that already exists.

For a fixed camera filming a turntable, choose **Turntable** when importing a
video. OpenCV tracks the rotation in the original frames and estimates the
camera tilt from the disk ellipse. The app shows the estimated period and lets
you save one frame every 3°, 4°, 5°, or 10° over one full revolution. Those
choices yield 120, 90, 72, or 36 photos. Use 10° for a quick reconstruction
test. The video must contain a complete revolution and enough distinct frames
for the chosen spacing.

Open **Sources → Video** to see the original file, the rotation estimate, and
the selected frame spacing. **Open video** launches the system player.
**Images** shows the imported frames and how the selected spacing determines
the photo count. **Masks** shows the generated masks.

**Cameras → Poses** shows the camera model. **Cameras → COLMAP** shows prepared
and undistorted images and available model files. For a turntable project with
saved poses, **Build feature database** runs masked SIFT, matches nearby frames
around the turn, and triangulates sparse tracks with the saved cameras fixed.
The database and sparse model are written to the project's `temp/colmap_features`.
Once a binary sparse model is ready, **Inspect 3D tracks** opens the bundled
COLMAP viewer. Double-click a point to inspect its observations and reprojection
errors. Double-click a camera to see its image and connected views. macOS opens
the viewer inside the app. Other desktop systems open it in the browser.

For a video turntable project, **Refine turntable poses** uses the saved
angles and COLMAP-guided matches at 4 px to fit the shared rotation axis.
**Reconstruct with refined poses** creates a separate project from the same
photos and masks. It resumes the photogrammetry pipeline at undistortion.
The refined project identifies its active poses under **Cameras → COLMAP**.

For a video turntable project, open **Settings → Rim dimensions** to record
the wheel size (for example, `17×8.0`), offset (`ET+24`), bolt pattern (`4×100`),
and the source of the specifications. These can be saved before measuring the
wheel. With foreground masks and estimated cameras available, **Fit rim and
refine masks** fits the visible front lip and clips the existing masks. With
outer measurements it projects a barrel of the measured proportions. With no
measurements it bounds the projection using the front lip and the axis vanishing
point, without estimating a physical scale. **Preview fitted masks** shows the
fitted lip and the pixels removed from the selected frame. **Reconstruct with rim geometry** uses the
fitted masks in a separate project. The camera model from the source project
is used by default. **Use fitted camera poses** selects the experimental pose
estimate from the rim fit.

Open **Sources → Masks** to browse the fitted masks. The gallery selects
**Rim-refined** after a fit and offers **Original** for comparison. You can
rerun the fit and start a reconstruction from this tab.

After a video turntable project reaches **Dense**, open **Wheel analysis**.
**Analyze rim profile** compares a geomdl spline with a linear profile on
reserved sectors and displays the deviation map and 3D flange preview. The
analysis folder also contains the OBJ. **Check five-spoke symmetry** estimates
the phase for a wheel with five identical spokes, checks each spoke against the
other four and records candidate points and RGB vetoes. Both actions read the
saved Dense cloud. Their results are shown for that cloud's generation.

Install the analysis dependencies into the Python environment the app uses for
turntable masks (`rembg-venv` in the tools directory):

```sh
"$tools/rembg-venv/bin/python" -m pip install -r python/requirements-wheel-analysis.txt
```

On Windows, the interpreter in that environment is `rembg-venv/Scripts/python.exe`.

After Dense, open **Mesh → Advancing front** and click **Build advancing front**
to generate an alternate mesh from the existing OpenMVS point cloud and its
camera visibility. That subtab previews the experimental result. The
**Pipeline mesh** subtab shows the surface used for texturing. These controls
require a COLMAP build with `guided_geometric_verifier` or
`advancing_front_mesher`, respectively. The macOS COLMAP 4.2.1 build was tested.

With the turntable Python dependencies installed, run the video and camera
checks without opening the app:

```sh
python3 python/turntable_poses.py --check
python3 python/turntable_poses.py --video /path/to/video.mp4 --analyze
```

The experimental depth-space mesh trim can also use PCL to protect pixels
near an occlusion boundary. The macOS helper build installs PCL and builds
`pcl_depth_edges`. With PCL 1.12 or newer installed, build the helper from the
repository root.

```sh
cmake -S CPP/PclDepthEdges -B build/pcl_depth_edges -DCMAKE_BUILD_TYPE=Release
cmake --build build/pcl_depth_edges
```

Run it on a saved turntable holdout workspace containing `split.json` and its
OpenMVS depth maps. Use the binary PLY mesh for that workspace and a fresh
output path.

```sh
python3 python/turntable_mesh_free_space.py \
  "$project_dir" "$depth_workspace" "$source_ply" "$output_ply" \
  --depth-space-only --pcl-depth-edges build/pcl_depth_edges/pcl_depth_edges
```

The same build also provides `pcl_depth_triangles`. Use it to compare local
depth-map triangulation with Poisson on a turntable holdout. The input workspace
needs RGB-filtered OpenMVS maps with their original matching confidence.

```sh
python3 python/turntable_pcl_mesh.py "$depth_workspace" "$output_ply" \
  --pcl-triangles build/pcl_depth_edges/pcl_depth_triangles
```

Save that command's JSON report along with the mesh to run the experimental
TSDF fusion. It uses `scikit-image` for surface extraction. The example uses the
voxel size and wider depth band from the `ssr-5` holdout experiment.

```sh
python3 python/turntable_tsdf.py "$depth_workspace" "$output_ply" "$face_report" "$fused_ply" \
  --voxel 0.0075 --truncation 0.06
```

The boundary recovery experiment uses `--voxel 0.005 --recover-boundary observed`.
It extracts from cells with an observed depth at each corner. Run the PCL
depth-space trim on the result to reproduce the combined approach.

To remove small edge-connected components from that mesh, pass their minimum
surface area in squared scene units. The `ssr-5` test used a 0.005 voxel grid.

```sh
python3 python/turntable_mesh_components.py "$trimmed_ply" "$cleaned_ply" --min-area 0.0004
```

![alt text](https://raw.githubusercontent.com/edin45/simple_photogrammetry_gui/master/readme_imgs/scanning_screen_v1.1.2.png)

Lastly, choose **Photogrammetry** or **Gaussian Splatting**, select a quality, and click **Start**. Photogrammetry pauses when the mesh is ready. Inspect the geometry in **Mesh**, then click **Texture the mesh** to save **textured.obj** in the output folder and preview the textured model in **Texture**. A Gaussian splat is saved as **export_&lt;steps&gt;.ply** (export_30000.ply with the default 30,000 training steps).

In a turntable photogrammetry project, open **TSDF** after Dense and select
**Build TSDF comparison**. It estimates fresh CPU preview depth maps from the
saved images, poses and masks, then compares **Baseline** with **Spoke
protection** on a shared TSDF surface. Spoke protection is experimental. It
retains more shallow surface detail and adds a conservative cross-view BRIA
cut. It does not replace **Mesh**, change **Texture**, or overwrite a saved
`experiments/tsdf.ply`, which remains available as **Saved TSDF**.

The comparison needs the project's OpenMVS build, `pcl_depth_edges` and
`pcl_depth_triangles` from the tools build above, and `scikit-image` in the same
Python environment as the turntable tools. It writes a pair of previews and an
input/profile report under `experiments/`. To run the same operation without
starting the application:

```sh
"$tools/rembg-venv/bin/python" python/turntable_tsdf_preview.py "$project_dir" \
  --tools "$tools" --pcl-helpers build/pcl_depth_edges
```

Omit `--pcl-helpers` when both helpers are already in the tools directory.

The ⚙ button (⌘, on macOS) opens Settings, which are kept between launches. The ⓘ button opens About. Its **Turntable** tab covers video capture, mask refinement, camera poses, Dense analysis, and mesh previews.

## Building:

### Windows:
    ```
    git clone https://github.com/edin45/simple_photogrammetry_gui.git
    cd simple_photogrammetry_gui
    flutter clean
    flutter pub get
    flutter build windows --release
    ```

   then alongside the simple_photogrammetry_gui.exe (in the build/windows/runner/Release folder) put your desired (compiled!) version of openmvs as a zip file called openmvs.zip (zip the contents of the folder not the folder itself, or it will not work).
   
   Along with zip files of:
  
   - decimateMesh.exe (compiled from python/decimateMesh.py using command: pyinstaller --onefile decimateMesh.py --collect-all pymeshlab)
   - resizeImages.exe (compiled from python/resizeImages.py using command: pyinstaller --onefile resizeImages.py)
   - texrecon.exe (is in the folder mvs-texturing)

### Linux (Ubuntu 22.04 Docker):

This is experimental - so it could have issues,
but if it works it should compile all dependencies, collect them and set them up, and finally package everything into a nice .AppImage
this should work on pretty much all Linux distros as we create an Ubuntu 22.04 docker & compile in there.
    
    ```
    git clone https://github.com/edin45/simple_photogrammetry_gui.git
    cd simple_photogrammetry_gui/linux_compilation_scripts_wip
    docker build -t simple_photogrammetry_gui_box .
    docker run -it -v $(pwd)/..:/workspace/simple_photogrammetry_gui simple_photogrammetry_gui_box /bin/bash
    cd /workspace
    cp simple_photogrammetry_gui/linux_compilation_scripts_wip/compile_dependecies.sh .
    cp simple_photogrammetry_gui/linux_compilation_scripts_wip/build_appimage.sh .
    ./compile_dependecies.sh
    ./build_appimage.sh
    cp *.AppImage simple_photogrammetry_gui/
    ```

### macOS:

Requires the full Xcode app (the Command Line Tools alone are not enough),
[Homebrew](https://brew.sh), and CocoaPods (`brew install cocoapods`).

1. Build the helper programs. This installs Homebrew packages (including COLMAP),
   compiles OpenMVS (its libraries come from vcpkg, so the first run takes a
   while), mvs-texturing, PoissonRecon and fast_downscaler, installs PyMeshLab
   for decimateMesh in its own Python environment, downloads Brush for
   Gaussian splatting (Apple Silicon only), and links them into
   `~/Library/Application Support/simple_photogrammetry_gui/bin`:

    ```sh
    bash macos_compilation_scripts/build_tools.sh
    ```

   This also copies the turntable Python scripts into the tools directory.
   Turntable video needs a Python environment with rembg, NumPy, Pillow,
   OpenCV, SciPy and ONNX Runtime, plus the BRIA RMBG-2.0 weights for masks.
   The app looks for `rembg-venv/bin/python` and `bria-rmbg.onnx` in the tools
   directory before checking the other configured locations.

   The sources and builds go to `~/Library/Caches/simple_photogrammetry_gui`
   (about 6 GB, most of it vcpkg); set `WORK_DIR` to use another folder. Most
   programs in `bin` are links into that folder, so keep it: if a cleaning tool
   empties `~/Library/Caches`, the app reports the programs as missing. Running
   the script again rebuilds only what is gone.

   The app uses the first of these folders that contains the helper programs:
   the directory in `SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY`, then
   `Contents/Resources/photogrammetry/bin` inside the `.app`, then the
   Application Support folder above. This script fills that last folder.
   The build script also accepts `SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY`
   as the installation destination. Copying the programs into the `.app` is a
   separate step.

2. Run the app:

    ```sh
    flutter pub get
    flutter run -d macos
    ```

COLMAP runs on the CPU on macOS; OpenMVS (dense point clouds) and Brush
(Gaussian splats) use the GPU through Metal.

The app sandbox is turned off in `macos/Runner/*.entitlements`, because the app
runs these helper programs from outside its own bundle.

### Nix

The Nix build supports x86-64 Linux and provides two variants. Both include the
command-line programs used by the reconstruction pipeline.

| Variant | Run in one command | Native dependencies | Host requirement |
| --- | --- | --- | --- |
| CUDA | `nix run .#cuda` | CUDA-enabled COLMAP and OpenMVS | An NVIDIA driver compatible with CUDA 12.9 |
| CPU | `nix run .#cpu` | CPU-only COLMAP and OpenMVS | No NVIDIA driver |

Install a current version of [Nix](https://nixos.org/download/), then run the
variant that matches the computer. The CPU choice concerns the photogrammetry
pipeline. Gaussian splatting uses Brush and has its own graphics hardware
requirements.

To keep a `result` link instead of launching immediately, build a variant and
run its launcher:

```sh
nix build .#cuda
./result/bin/simple_photogrammetry_gui
```

Replace `cuda` with `cpu` for the CPU package. The unqualified `nix run` and
`nix build` commands currently select CUDA by default.

To work on the Flutter source, enter a temporary shell containing Flutter and
the CUDA build libraries. Set the same application mode used by the CUDA
package when launching the unwrapped application:

```sh
nix develop
SIMPLE_PHOTOGRAMMETRY_GPU_TYPE=cuda flutter run -d linux
```

To load the development shell automatically, install
[direnv](https://direnv.net/docs/installation.html), add its hook to your shell,
review `.envrc`, and approve it once:

```sh
direnv allow
```

`.envrc` contains only `use flake`, so it loads the same pinned tools as
`nix develop`. Direnv requires approval because `.envrc` is shell code from the
checkout.

For an explanation of the Nix files, dependency pinning, CI checks, and local
validation, see [Maintaining the Nix build](docs/nix.md).
 
## Based on:

 OpenMVS: https://github.com/cdcseacave/openMVS
 
 Colmap: https://colmap.github.io/
 
 mvs-texturing: https://github.com/nmoehrle/mvs-texturing

 PoissonRecon: https://github.com/mkazhdan/PoissonRecon
 
 Brush: https://github.com/ArthurBrussee/brush
