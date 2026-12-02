# 13: Actions when the job is done

**What to build:** When a job finishes, buttons appear next to the status: "Show in Finder" selects the result file, "Open" opens it with the default app, and "Save as ZIP" packs `textured.obj`, its `.mtl` and all texture images into one file for sharing.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Show in Finder on macOS, the matching action in Explorer on Windows and the file manager on Linux
- [x] The ZIP contains the OBJ, the MTL and every texture it references
- [x] Splat results get Show in Finder and Open too

**Source:** NinjaKristo/simpogramm `11a8dcf` ("Reveal", Windows only); sdawka `81e26f8` (`textured_mesh.zip` and a preview image).

**Size:** about half a day.

## Comments

**2026-12-02, done.** When the status is "Done" or "Done · 18 min", three buttons sit under it. Show in Finder runs `open -R` on macOS, Show in Explorer runs `explorer /select,` on Windows, and Show in File Manager asks the FreeDesktop file manager to select the file, then opens the folder with `xdg-open` if that fails. Open uses the default app (`open`, `cmd /c start`, or `xdg-open`). Save as ZIP writes `textured_mesh.zip` beside `textured.obj`: the OBJ, each MTL it names, and every texture those materials reference (`map_Kd` and the other map lines; a commented line is left out). A missing texture is reported and no zip is left behind. A splat offers Show in Finder and Open for `export_<steps>.ply`, and no zip. The buttons stay hidden if that result file is missing. A failure uses the existing alert. Checked with `flutter test test/result_files_test.dart` (8 passed). The window was not opened.
