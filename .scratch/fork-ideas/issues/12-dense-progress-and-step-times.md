# 12: Progress for dense reconstruction, time per step

**What to build:** Like the Brush training bar, a progress bar for dense reconstruction ("Depth maps 12 of 33") and the elapsed time of each step, so long photogrammetry runs don't look frozen. The total time is shown when the job is done.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Progress comes from OpenMVS's output: the total from "Selecting images for dense reconstruction completed: N images", one step per "Depth-map for image N estimated"
- [x] Each step's duration is shown when it finishes
- [x] Total elapsed time on Done

**Source:** NinjaKristo/simpogramm `856efe3`, `11a8dcf` (reads OpenMVS's log, stage timeline). The line format was checked against our Metal build on the Sceaux Castle run: 33 images, 33 depth-map lines.

**Size:** about half a day.

## Comments

**2026-12-02, done.** While DensifyPointCloud runs, the bar reads "Depth maps 12 of 33". The total is the "Selecting images…" line. Each "Depth-map for image N estimated" line counts one image, and N is the image number, not the count. OpenMVS estimates the same images again on later passes, so a repeated image number starts the next pass and the bar fills again instead of sitting full. Each status is timed from when it appears until the next one, and that line stays on screen ("7/10 Densifying Point Cloud · 4 min 5 s") and in `job.log`. Done shows the whole job, "Done · 18 min". The line was checked against a Metal densify log (62 images, three passes). It was not watched in the open window.
