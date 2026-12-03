# 16: Turntable photogrammetry videos

**What to build:** Select Video offers a turntable clip: the object spins and the camera stays in one place. The app extracts frames the same way as card 07, cuts the background out of every frame with rembg's `bria-rmbg` (BRIA RMBG-2.0), and passes those masks to COLMAP (`ImageReader.mask_path`) with sequential matching and one shared camera. The ordinary video dialog keeps its hint that the camera has to move around a still object.

**Blocked by:** None (research first)

**Status:** needs-triage

- [x] Mask model is rembg's `bria-rmbg` (BRIA RMBG-2.0)
- [ ] Select Video offers Turntable as its own choice
- [ ] Frames are extracted as in card 07, then masked with `bria-rmbg`, and COLMAP receives the masks
- [ ] The near-duplicate warning does not treat a continuous turn, or a clip that loops, as one photo to keep
- [ ] A turntable wheel test reconstructs

**Source:** "foreground masking for turntables" in NinjaKristo/simpogramm's SUGGESTIONS.md; no fork implements it. The moving-camera video path is card 07.

**Size:** a research spike first.

## Comments

**2026-12-03, mask model.** The cutout is rembg's `bria-rmbg`, BRIA RMBG-2.0. It runs at 1024×1024 and returns a soft gray matte, which the app thresholds so the background is black. COLMAP ignores only black pixels. Each mask is the image name plus `.png` (`frame_0001.jpg.png`) and matches the size of the scaled frame in `temp/images_scaled`. The weights are CC BY-NC 4.0, and this app is GPLv3, so the model file stays out of the repo and out of `build_tools.sh`. rembg itself is MIT and runs on CPU. A gray rim, a looping clip, and an unmarked rim can still fail after the room is removed.

**2026-12-03, rims1 on the ordinary video path.** `1109945093-preview.mp4` became project rims1: 80 frames, 898×506, sequential matching, overlap 30, one shared camera, no frames left out. Alignment kept 0 reconstructions. The pose graph contradicted itself and bundle adjustment deleted every 3D point. An earlier run of the same clip had 40 frames, and the near-duplicate check grouped all of them because the picture repeats about every 8 frames (frame_0006 and frame_0014 were identical). SSR (`IMG_4037.mp4`, 20 frames at 1280×720, 10 registered, 776 points) is a moving-camera clip and stays on the card 07 path. A rim looks almost the same after a small turn, so the wheel test needs a full revolution and a visible mark on the object.
