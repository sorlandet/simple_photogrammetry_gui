# 12: Progress for dense reconstruction, time per step

**What to build:** Like the Brush training bar, a progress bar for dense reconstruction ("Depth maps 12 of 33") and the elapsed time of each step, so long photogrammetry runs don't look frozen. The total time is shown when the job is done.

**Blocked by:** None (can start immediately)

**Status:** needs-triage

- [ ] Progress comes from OpenMVS's output: the total from "Selecting images for dense reconstruction completed: N images", one step per "Depth-map for image N estimated"
- [ ] Each step's duration is shown when it finishes
- [ ] Total elapsed time on Done

**Source:** NinjaKristo/simpogramm `856efe3`, `11a8dcf` (reads OpenMVS's log, stage timeline). The line format was checked against our Metal build on the Sceaux Castle run: 33 images, 33 depth-map lines.

**Size:** about half a day.
