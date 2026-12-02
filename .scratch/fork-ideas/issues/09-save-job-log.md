# 09: Save each job's log in the output folder

**What to build:** Every command the app runs, and every line those programs print, goes into a log file in the job's output folder, so a failed or finished job can still be examined after the app is closed. Today the log exists only in the window.

**Blocked by:** None (can start immediately)

**Status:** needs-triage

- [ ] Written while the job runs, with timestamps and the full command lines
- [ ] Brush's redrawn progress lines are filtered as in the window, so the file stays small
- [ ] The file survives quitting the app and a crash

**Source:** NinjaKristo/simpogramm `856efe3` (`simpogramm.log`). It writes and flushes every line, which is heavy for chatty tools; buffer instead.

**Size:** about two hours.
