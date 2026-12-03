# 17: Project list and pipeline detail

**What to build:** The main window is a list of projects beside the selected project's detail. A project is one job's output folder and its `job.json`. Choosing a row updates the detail in place, and nothing selected shows an empty prompt. The detail shows the job as tabs in pipeline order. Photogrammetry uses Settings, Sources, Cameras, Dense, Mesh, Texture, Scene, and Status. Gaussian splatting uses Settings, Sources, Cameras, Splat, Scene, and Status. Turntable jobs add Mask after Sources.

This reopens an in-app web view for the Scene tab on macOS. [ADR 0001](../../../docs/adr/0001-splat-viewer-in-the-browser.md) still sends the splat itself to the system browser. The scene page is served on 127.0.0.1, as that viewer already is, because a `file://` URL cannot fetch the model.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] The list and the detail sit side by side. A row shows the folder name, the mode, and the status from `job.json`. Choosing it updates the detail in place.
- [x] The tab set above stays fixed for the mode. A stage with no file says it has not run, or shows the failure recorded for it.
- [x] While a job runs, the open tab follows the current stage until the user picks one. Start, Resume, and Start over stay on that project.
- [x] Sources, Cameras, Dense, Mesh, Texture, and Splat are Flutter views. Scene is the only web view, and it is created only while that tab is open.
- [x] On macOS, Scene shows the textured mesh in a local Three.js page: the OBJ, its MTL, and the textures. On Windows and Linux the result still opens in the browser.
- [x] Scene can preview the PLY mesh before texturing
- [x] Refresh projects rereads the saved list and keeps the current selection. Opening another folder preserves entries added outside the app.

**Source:** The window layout agreed for the next UI pass. Flutter's large-screen guidance is a sidebar that updates the detail without pushing a route ([navigation tutorial](https://docs.flutter.dev/learn/pathway/tutorial/navigation)). The loopback server is card 14. `webview_flutter` 4.14 covers macOS and does not cover Windows or Linux.

**Size:** about three days.

## Comments

**2026-12-03.** Card 22 adds a Settings tab in front of Sources. The pipeline tabs are otherwise the same.

**2026-12-03, scene.** On the rims project, Scene shows the textured mesh. The page is Three.js r149, served on 127.0.0.1, with textured.obj, textured.mtl, and the map_Kd images. Dragging orbits the mesh. Texture then shows the Flutter line "Ready · textured.obj", so the web view is present only while Scene is selected. Windows and Linux open that same page in the browser; that path was not run on those systems. The splat still opens in the system browser. Checked in the macOS window.

**2026-12-03, shell.** The list sits beside the detail. Remembered folders stay in the list, most recent first, and a fresh start leaves the detail on "Select a project, or open a folder." Choosing a row updates the detail in place. Photogrammetry shows Sources, Cameras, Dense, Mesh, Texture, and Scene. Gaussian splatting shows Sources, Cameras, Splat, and Scene. A stage with no file says it has not run, and a failure shows on the stage that failed. Opening a job whose next step is dense opens Dense, with that pane's text. Picking a tab keeps it until the project or the mode changes. Start, Resume or Retry, and Start over stay on the selected project. A folder with no `job.json` says Not started and does not keep the previous photos. Change Output Folder adds the folder to the list. Scene shows "The scene preview will show the finished model here." The web view and the Three.js page are still to build. Checked in the macOS window. `flutter test` reported 120 passed and 4 skipped before the last view fixes; those fixes were checked in the window.

**2026-12-03.** Commit `134c040` added PLY preview for reviewing the mesh before texturing and moved live job progress and output to the Status tab.

**2026-12-04.** In `da3c95f`, the refresh button next to Projects rereads the platform preferences. Project-list writes reread the saved list first, preserving imports recorded since the window opened. The Cameras tab recognises complete TXT and BIN turntable models. The project-shell tests cover the refresh button, preserved selection, and concurrent project opens after an import.
