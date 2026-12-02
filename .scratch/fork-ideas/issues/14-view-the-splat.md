# 14: View the splat result

**What to build:** One click from a finished splatting job opens the splat in a viewer, with the camera already looking at the object. The viewer is bundled and works offline; the file never leaves the computer.

**Blocked by:** 13 (adds the place for result actions)

**Status:** done

- [x] Opens from the Done actions
- [x] Works offline, with no upload
- [x] The first view frames the object
- [x] Decision recorded: a web view inside the app, or a local page in the browser

**Source:** sdawka `c1a5ec3`, `a1ac778` and its camera fixes: SuperSplat Viewer 1.30.2 (MIT) in an iframe, framed on the middle 90% of COLMAP's sparse points and approached from the mean camera position. Caveats: it relies on SuperSplat internals, and for full 360° orbits the mean camera position lies near the object.

**Size:** one to two days.

## Comments

**2026-12-02, done.** View, on a finished splat, opens SuperSplat Viewer 1.30.2 in the system browser. The app serves the bundled page, the ply and the camera settings on 127.0.0.1, so the file stays on the computer and the page works with no network. The choice of the browser over an in-app web view is `docs/adr/0001-splat-viewer-in-the-browser.md`. The first camera looks at the middle 90% of the sparse points in `temp/images_scaled/0`, from the direction of the average registered camera. The viewer turns the splat halfway around Z, and the camera is written in that frame. Photos taken all the way around the object put that average on the object, and the view then uses the world's axis. When the sparse model is gone, the camera frames the ply. Checked with `flutter test test/splat_viewer_test.dart test/result_files_test.dart` (17 passed). The browser was not opened.
