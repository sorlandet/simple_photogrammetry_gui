# 07: Start from a video

**What to build:** "Select Video" picks a video file. The app extracts frames into a new folder, selects that folder as the image folder, and runs the job with video matching and one shared camera. The dialog explains that the camera has to move around a still object, because a spinning object filmed from one spot cannot be reconstructed.

**Blocked by:** None (can start immediately)

**Status:** needs-triage

- [ ] Works with `.mp4` and `.mov` from an iPhone
- [ ] Frames chosen by frames per second or by a target count; progress shown; Stop works
- [ ] The frames are written into the project from card 18, that project is selected, and the job uses sequential matching with one shared camera
- [ ] A missing extraction tool is reported clearly; on macOS it is found even when the app is started from Finder, whose PATH lacks `/opt/homebrew/bin`
- [ ] The camera-movement hint appears in the video dialog

**Source:** two implementations to choose from:
- NinjaKristo/simpogramm `608b294`: FFmpeg, with fps, interval, target-count and scene-change sampling, trimming and duplicate removal (`mpdecimate`).
- promiseeuler `44945b5`, `f0695f8`: OpenCV keeps the sharpest, well-exposed, visibly different frames of every second (Laplacian variance and dHash).

FFmpeg would be installed by the build script; OpenCV could live in the existing Python environment.

**Size:** about a day.
