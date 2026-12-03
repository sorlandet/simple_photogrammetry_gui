# 10: Resume an interrupted or failed job

**What to build:** If the app quits, crashes or a step fails, the next start offers to resume that job. The job's settings (input, mode, quality, matching) are saved with it, and on resume the pipeline skips every step whose results already exist and are complete, continuing from the first missing one. After a failure the choice is "Retry from the failed step" or "Start over".

**Blocked by:** 04 (it defines which results each step must produce)

**Status:** done

- [x] The job file in the output folder holds the settings and the last completed step, written atomically
- [x] Quitting during dense reconstruction and resuming continues there, without redoing alignment
- [x] Incomplete results, such as a partly copied photo set, are redone
- [x] "Start over" clears the job's temporary files
- [x] Turntable photogrammetry resumes with a complete TXT or BIN camera model. An incomplete one is rebuilt from the camera alignment step.

**Source:** NinjaKristo/simpogramm `360eaae`, `11a8dcf` (`simpogramm-job.json`, skips stages whose files exist, Retry/New job dialog); sdawka's per-stage checkpoint markers. Avoid NinjaKristo's "two or more frames means the copy finished" shortcut and its non-atomic writes.

**Size:** about two days.

## Comments

**2026-12-02, done.** The output folder keeps `job.json`. It is written to `job.json.partial` and then renamed over the real file, so a crash keeps the previous copy. The file stores the photo folder, photogrammetry or splat, quality, matching, overlap, meshing, splat steps, the last finished step, and the step that failed. A quit or a crash leaves the failure empty.

Pressing Start when that file describes an unfinished job asks before anything runs. An interruption offers Resume. A failure offers Retry from the failed step. Both sit next to Start over. Dismissing the dialog does not start. Resume uses the saved settings and continues from the first step whose result is missing or incomplete, including a photo copy that is short or still empty. A copy that already has every photo is left as it is. Dense reconstruction that stopped is run again, and alignment is not. Start over deletes `temp/` and the job file, and leaves a finished result such as `textured.obj` in place. A job whose every step is complete does not ask.

Checked with `flutter test` (113 passed, 4 skipped). The window was not opened.

**2026-12-04.** In `da3c95f`, turntable photogrammetry writes its model directly and resumes from that model. Earlier checkpoints at feature extraction or matching resume at camera alignment when the model is missing. The app saves a replacement TXT model in a clean directory so stale BIN files cannot take precedence. Dense reconstruction reuses prepared OpenMVS masks and discards depth maps from an older unmasked run when it first prepares those masks. Regression tests exercise a saved TXT model and an older incomplete checkpoint.
