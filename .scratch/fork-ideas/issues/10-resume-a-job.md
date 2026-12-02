# 10: Resume an interrupted or failed job

**What to build:** If the app quits, crashes or a step fails, the next start offers to resume that job. The job's settings (input, mode, quality, matching) are saved with it, and on resume the pipeline skips every step whose results already exist and are complete, continuing from the first missing one. After a failure the choice is "Retry from the failed step" or "Start over".

**Blocked by:** 04 (it defines which results each step must produce)

**Status:** needs-triage

- [ ] The job file in the output folder holds the settings and the last completed step, written atomically
- [ ] Quitting during dense reconstruction and resuming continues there, without redoing alignment
- [ ] Incomplete results, such as a partly copied photo set, are redone
- [ ] "Start over" clears the job's temporary files

**Source:** NinjaKristo/simpogramm `360eaae`, `11a8dcf` (`simpogramm-job.json`, skips stages whose files exist, Retry/New job dialog); sdawka's per-stage checkpoint markers. Avoid NinjaKristo's "two or more frames means the copy finished" shortcut and its non-atomic writes.

**Size:** about two days.
