# 15: Find helper programs inside the app bundle

**What to build:** The app also looks for its helper programs inside the `.app`, and an environment variable can point it at another tools folder. This is the first step towards a self-contained app that can be copied to another Mac without running the build script.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Lookup order: environment variable, then the bundle, then the current Application Support folder
- [x] The missing-tools dialog lists every place it looked
- [x] The macOS build script installs both turntable scripts in the configured tools directory
- [ ] Follow-up, not in this ticket: copy the tools and their libraries into the bundle and sign them

**Source:** stoneburner `966297a` (`Contents/Resources/photogrammetry/bin`, `SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY`); EveraertJan's `stage_dependencies.sh` shows the bundling part: copy the dylibs, add an `@executable_path` rpath, ad-hoc sign.

**Size:** about two hours for the lookup; bundling is a larger job (vcpkg and Homebrew libraries).

## Comments

**2026-12-02, done.** The app uses the first folder that contains every helper program. On macOS that is a folder passed in by tests, then `SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY`, then `Contents/Resources/photogrammetry/bin` inside the `.app`, then `~/Library/Application Support/simple_photogrammetry_gui/bin`. A folder that has only some of the programs does not hide a later complete one. A link counts as present, which is how `build_tools.sh` installs them. When none is complete, the dialog names every folder and what it lacked. Linux still uses `$APPDIR/usr/bin`, with the same variable ahead of it. Copying the programs into the bundle and signing them is still a follow-up.

**2026-12-04.** In `da3c95f`, `build_tools.sh` copies `turntable_masks.py` and `turntable_poses.py` into Application Support or into the directory set by `SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY`. The installer test checks both copies in a temporary tools directory before the native build. The turntable Python environment and BRIA weights are set up separately as described in the [README](../../../README.md#macos).
