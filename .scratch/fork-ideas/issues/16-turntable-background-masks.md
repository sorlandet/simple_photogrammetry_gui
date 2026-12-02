# 16: Turntable capture with background masks

**What to build:** Objects that spin in front of a fixed camera can be reconstructed: the app cuts the background out of every photo or frame and gives COLMAP the masks, so only the object's own features are matched. This is the case that failed with the spinning-wheel video, where COLMAP matched the static background.

**Blocked by:** None (research first)

**Status:** needs-triage

- [ ] Research: background subtraction for a plain background, or a segmentation model; choose one
- [ ] COLMAP receives the masks (`ImageReader.mask_path`)
- [ ] A turntable wheel test reconstructs

**Source:** "foreground masking for turntables" in NinjaKristo/simpogramm's SUGGESTIONS.md; no fork implements it.

**Size:** a research spike first.
