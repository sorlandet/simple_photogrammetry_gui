# The splat opens in the system browser

A finished splat is shown with SuperSplat Viewer 1.30.2, the MIT-licensed
static site shipped in `assets/supersplat_viewer/`. The app serves that site,
the ply, and a settings file on 127.0.0.1, then opens the page in the system
browser.

An in-app web view would need a different native toolkit on macOS, Windows and
Linux, and the scanning window has no room for a viewer. The page loads the
splat with fetch, so a `file://` URL does not work. The loopback server answers
only for the viewer files, that one ply, and its settings. The ply is not
uploaded, and viewing does not need a network.

The first camera looks at the middle 90% of COLMAP's sparse points, from the
direction of the average registered camera. The viewer turns an imported splat
halfway around Z, so the camera is written in that frame. Photos taken all the
way around an object put that average on the object; the view then uses the
world's axis. When the sparse model is gone, the camera frames the ply itself.
