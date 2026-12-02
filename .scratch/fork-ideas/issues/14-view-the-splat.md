# 14: View the splat result

**What to build:** One click from a finished splatting job opens the splat in a viewer, with the camera already looking at the object. The viewer is bundled and works offline; the file never leaves the computer.

**Blocked by:** 13 (adds the place for result actions)

**Status:** needs-triage

- [ ] Opens from the Done actions
- [ ] Works offline, with no upload
- [ ] The first view frames the object
- [ ] Decision recorded: a web view inside the app, or a local page in the browser

**Source:** sdawka `c1a5ec3`, `a1ac778` and its camera fixes: SuperSplat Viewer 1.30.2 (MIT) in an iframe, framed on the middle 90% of COLMAP's sparse points and approached from the mean camera position. Caveats: it relies on SuperSplat internals, and for full 360° orbits the mean camera position lies near the object.

**Size:** one to two days.
