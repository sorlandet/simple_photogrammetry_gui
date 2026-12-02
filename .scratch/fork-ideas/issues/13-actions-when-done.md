# 13: Actions when the job is done

**What to build:** When a job finishes, buttons appear next to the status: "Show in Finder" selects the result file, "Open" opens it with the default app, and "Save as ZIP" packs `textured.obj`, its `.mtl` and all texture images into one file for sharing.

**Blocked by:** None (can start immediately)

**Status:** needs-triage

- [ ] Show in Finder on macOS, the matching action in Explorer on Windows and the file manager on Linux
- [ ] The ZIP contains the OBJ, the MTL and every texture it references
- [ ] Splat results get Show in Finder and Open too

**Source:** NinjaKristo/simpogramm `11a8dcf` ("Reveal", Windows only); sdawka `81e26f8` (`textured_mesh.zip` and a preview image).

**Size:** about half a day.
