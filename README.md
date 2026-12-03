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

With the turntable Python dependencies installed, run the video and camera
checks without opening the app:

```sh
python3 python/turntable_poses.py --check
python3 python/turntable_poses.py --video /path/to/video.mp4 --analyze
```

![alt text](https://raw.githubusercontent.com/edin45/simple_photogrammetry_gui/master/readme_imgs/scanning_screen_v1.1.2.png)

Lastly, choose **Photogrammetry** or **Gaussian Splatting**, select a quality, and click **Start**. Photogrammetry pauses when the mesh is ready. Inspect the geometry in **Mesh**, then click **Texture the mesh** to save **textured.obj** in the output folder and preview the textured model in **Texture**. A Gaussian splat is saved as **export_&lt;steps&gt;.ply** (export_30000.ply with the default 30,000 training steps).

The ⚙ button (⌘, on macOS) opens Settings, which are kept between launches. The ⓘ button opens About, which explains each step of the pipeline, the tools it uses, and how to take photos that reconstruct well.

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
