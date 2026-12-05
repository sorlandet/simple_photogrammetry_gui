# 11: Mesh and splat from one camera alignment

**What to build:** A third mode, "Both", runs feature extraction, matching and camera alignment once, then builds the textured mesh and the Gaussian splat from the same aligned cameras. It saves the repeated COLMAP time, and both results share one coordinate frame.

**Blocked by:** None (can start immediately)

**Stage:** backlog

**Status:** needs-triage

- [ ] The mode switch offers Photogrammetry, Gaussian Splatting and Both
- [ ] COLMAP runs once, and both `textured.obj` and the splat appear in the output folder
- [ ] The status line and progress cover both branches

**Source:** NinjaKristo/simpogramm `81274a4` (`ReconstructionMode.both`, shared dataset that feeds Brush and OpenMVS).

**Size:** about a day.
