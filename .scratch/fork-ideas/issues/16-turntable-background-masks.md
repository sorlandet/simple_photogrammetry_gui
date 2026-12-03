# 16: Turntable photogrammetry videos

**What to build:** Select Video offers a turntable clip: the object spins and the camera stays in one place. The app extracts frames the same way as card 07, cuts the background out of every frame with rembg's `bria-rmbg` (BRIA RMBG-2.0), and passes those masks to COLMAP (`ImageReader.mask_path`) with sequential matching and one shared camera. The ordinary video dialog keeps its hint that the camera has to move around a still object.

**Blocked by:** None (research first)

**Status:** needs-triage

- [x] Mask model is rembg's `bria-rmbg` (BRIA RMBG-2.0)
- [x] Select Video offers Turntable as its own choice
- [x] Frames are extracted as in card 07, then masked with `bria-rmbg`, and COLMAP receives the masks
- [x] The near-duplicate warning does not treat a continuous turn, or a clip that loops, as one photo to keep
- [ ] A turntable wheel test reconstructs

**Source:** "foreground masking for turntables" in NinjaKristo/simpogramm's SUGGESTIONS.md; no fork implements it. The moving-camera video path is card 07.

**Size:** a research spike first.

## Comments

**2026-12-03, face of SSR.** Dense kept 4 of 101 depth maps, so the face was a broken figure. Giving OpenMVS the frames beside each photo on the turn kept all 101 depth maps and 190,788 points. That cloud was meshed and textured back onto SSR. The next turntable job writes `temp/turntable_neighbors.txt` and passes it to DensifyPointCloud.

**2026-12-03, app test of wheel4038.** Retriangulation was deleting the turntable model. A turntable mapper now skips it. Retry then reported "Limited alignment: 22 of 22 photos aligned, 155 points. Continuing." Dense fusion still wrote no depth maps, so there is no `model_dense.ply`. The mesh step now stops once with "DensifyPointCloud wrote no point cloud, so there is nothing to mesh" instead of launching PoissonRecon ten times.

**2026-12-03, thin cloud continues.** A turntable that registered its frames is limited, not poor, when the cloud is under 500 points, so the job continues. A turntable that missed the photos is still poor. A walk-around under 500 points is still poor. A turntable project gets a Mask tab after Sources. It shows the files in `temp/image_masks`.

**2026-12-03, turntable path.** Select Video has a Turntable choice. The job stays sequential with one shared camera, and the near-duplicate check keeps every frame. After the photos are scaled, `python/turntable_masks.py` runs rembg's `bria-rmbg`, thresholds the matte at 128, and writes `frame_0001.jpg.png` for COLMAP's `--ImageReader.mask_path`. rembg lives in the tools folder `rembg-venv`, not in `build_tools.sh`. One frame of rims1 (`frame_0001.jpg`, 898×506) produced a mask of the same size, 150400 white pixels and 303988 black. The wheel reconstruction is still open: it needs a full turn and a mark on the object.

**2026-12-03, local weights.** vehicle-studio already had rembg's `bria-rmbg` at `~/.rembg/models/bria-rmbg/bria-rmbg.onnx` (1,024,331,469 bytes, sha256 `5b486f08200f513f460da46dd701db5fbb47d79b4be4b708a19444bcd4e79958`, the checksum rembg 2.0.87 expects). A copy is at `models/bria-rmbg/bria-rmbg.onnx` and `.gitignore` keeps it out of the repo.

**2026-12-03, mask model.** The cutout is rembg's `bria-rmbg`, BRIA RMBG-2.0. It runs at 1024×1024 and returns a soft gray matte, which the app thresholds so the background is black. COLMAP ignores only black pixels. Each mask is the image name plus `.png` (`frame_0001.jpg.png`) and matches the size of the scaled frame in `temp/images_scaled`. The weights are CC BY-NC 4.0, and this app is GPLv3, so the model file stays out of the repo and out of `build_tools.sh`. rembg itself is MIT and runs on CPU. A gray rim, a looping clip, and an unmarked rim can still fail after the room is removed.

**2026-12-03, rims1 on the ordinary video path.** `1109945093-preview.mp4` became project rims1: 80 frames, 898×506, sequential matching, overlap 30, one shared camera, no frames left out. Alignment kept 0 reconstructions. The pose graph contradicted itself and bundle adjustment deleted every 3D point. An earlier run of the same clip had 40 frames, and the near-duplicate check grouped all of them because the picture repeats about every 8 frames (frame_0006 and frame_0014 were identical). SSR (`IMG_4037.mp4`, 20 frames at 1280×720, 10 registered, 776 points) is a moving-camera clip and stays on the card 07 path. A rim looks almost the same after a small turn, so the wheel test needs a full revolution and a visible mark on the object.
