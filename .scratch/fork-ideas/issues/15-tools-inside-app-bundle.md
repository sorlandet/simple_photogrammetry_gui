# 15: Find helper programs inside the app bundle

**What to build:** The app also looks for its helper programs inside the `.app`, and an environment variable can point it at another tools folder. This is the first step towards a self-contained app that can be copied to another Mac without running the build script.

**Blocked by:** None (can start immediately)

**Status:** needs-triage

- [ ] Lookup order: environment variable, then the bundle, then the current Application Support folder
- [ ] The missing-tools dialog lists every place it looked
- [ ] Follow-up, not in this ticket: copy the tools and their libraries into the bundle and sign them

**Source:** stoneburner `966297a` (`Contents/Resources/photogrammetry/bin`, `SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY`); EveraertJan's `stage_dependencies.sh` shows the bundling part: copy the dylibs, add an `@executable_path` rpath, ad-hoc sign.

**Size:** about two hours for the lookup; bundling is a larger job (vcpkg and Homebrew libraries).
