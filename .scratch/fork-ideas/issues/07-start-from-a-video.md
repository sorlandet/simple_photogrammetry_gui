# 07: Start from a video

**What to build:** "Select Video" picks a video file. The app extracts frames into a new folder, selects that folder as the image folder, and runs the job with video matching and one shared camera. The ordinary video mode asks the operator to move the camera around a still object. A fixed camera filming a spinning object uses [Turntable mode](16-turntable-background-masks.md).

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Works with `.mp4` and `.mov` from an iPhone
- [x] Frames chosen by frames per second or by a target count; progress shown; Stop works
- [x] The frames are written into the project from card 18, that project is selected, and the job uses sequential matching with one shared camera
- [x] A missing extraction tool is reported clearly; on macOS it is found even when the app is started from Finder, whose PATH lacks `/opt/homebrew/bin`
- [x] The camera-movement hint appears in the video dialog

**Source:** two implementations to choose from:
- NinjaKristo/simpogramm `608b294`: FFmpeg, with fps, interval, target-count and scene-change sampling, trimming and duplicate removal (`mpdecimate`).
- promiseeuler `44945b5`, `f0695f8`: OpenCV keeps the sharpest, well-exposed, visibly different frames of every second (Laplacian variance and dHash).

FFmpeg would be installed by the build script; OpenCV could live in the existing Python environment.

**Size:** about a day.

## Comments

**2026-12-03, start from a video.** Select Video opens a dialog that says to move the camera around a still object, because a spinning object filmed from one spot cannot be reconstructed. Frames per second starts at 2, and a target count starts at 40. Escape closes the dialog. The rims project stayed finished: 58 photos, completed texture, no shared-camera flag, and no second project. A generated one-second mp4 and mov each became JPEG frames. Stop kills ffmpeg and does not start the pipeline. The new job stores sequential matching and one shared camera. A missing FFmpeg is reported with the tools folder, /opt/homebrew/bin, /usr/local/bin, and PATH. Homebrew is still found when PATH is only /usr/bin and /bin.

**2026-12-04.** In `da3c95f`, FFmpeg still handles frames per second and target count for ordinary video. Turntable is a separate import mode that uses OpenCV to analyze and export source frames by angle. See [card 16](16-turntable-background-masks.md) for its sampling and reconstruction checks.
