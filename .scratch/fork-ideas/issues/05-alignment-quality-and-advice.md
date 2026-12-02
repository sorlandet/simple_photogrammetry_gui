# 05: Rate the camera alignment and advise how to reshoot

**What to build:** After camera alignment, the app reports how many photos were aligned and how many 3D points were found ("31 of 33 photos aligned, 4,812 points") and rates the result good, limited or poor. A poor result stops the job before minutes of dense reconstruction, with concrete advice: more overlap, walk around the object, one object only, avoid plain or shiny surfaces. A limited result continues with a warning.

**Blocked by:** 04 (stop at the step that failed)

**Status:** done

- [x] Counts are read from the sparse model that camera alignment writes
- [x] Starting thresholds: under 70% of photos aligned or under 500 points is poor; under 90% or under 2,000 points is limited; tuned on our test sets
- [x] Poor stops with advice; limited warns and continues; good shows the counts
- [x] Checked on the Sceaux Castle set (good) and the rims set (poor)

**Source:** sdawka `capture_diagnostics` reads the counts from the headers of `images.bin` and `points3D.bin`; `b876941` adapts it to the folder layout `global_mapper` writes.

**Size:** about half a day.

## Comments

**2026-12-02, done.** After `global_mapper`, the app reads the registered-photo count and the point count from the first 8 bytes of `images.bin` and `points3D.bin`, and compares them with the photos in the folder COLMAP was given. Under 70% aligned or under 500 points is poor and stops the job, in photogrammetry and in splatting, with reshoot advice. Under 90% or under 2,000 points is limited: the job continues and the warning stays on screen. Anything else shows the counts and continues. A model that cannot be read does not stop the job. The thresholds needed no change.

Scored the sparse models already on disk, without re-running COLMAP. Sceaux Castle (`sceaux-out/temp/sparse/0`): 11 of 11 photos, 4,757 points, good. The rims run that produced a model (`debug-rims/b/sparse_g/0`): 7 of 9 photos, 8 points, poor. A rims run that builds no model still stops earlier, with the card 04 message. The line was not checked in the open window.
