# 09: Save each job's log in the output folder

**What to build:** Every command the app runs, and every retained line those programs print, goes into a log file in the job's output folder, so a failed or finished job can still be examined after the app is closed.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Written while the job runs, with timestamps and the full command lines
- [x] Brush's redrawn progress lines are filtered as in the window, so the file stays small
- [x] The file survives quitting the app and a crash
- [x] The project has a Status tab for live output and progress

**Source:** NinjaKristo/simpogramm `856efe3` (`simpogramm.log`). It writes and flushes every line, which is heavy for chatty tools; buffer instead.

**Size:** about two hours.

## Comments

**2026-12-02, done.** Each job writes `job.log` in its output folder. A line is stamped with the local time. The full command is written to disk before the program starts. Program output is the same text the window shows, so Brush's redrawn progress and a repeated status line are left out. Output is held and written in chunks of 32 lines, or after two seconds, and again when a command ends, the job ends, or the app is told to quit. A chunk is flushed to disk, so quitting and a crash keep the lines already written. A later job in the same folder appends. The failure line is in the file as well as the status, because the status is gone once the window closes.

**2026-12-03.** Commit `134c040` moved live command output, progress, and step times onto the project's Status tab. The on-disk record remains `job.log` in the project folder.
