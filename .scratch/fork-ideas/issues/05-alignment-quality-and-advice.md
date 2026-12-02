# 05: Rate the camera alignment and advise how to reshoot

**What to build:** After camera alignment, the app reports how many photos were aligned and how many 3D points were found ("31 of 33 photos aligned, 4,812 points") and rates the result good, limited or poor. A poor result stops the job before minutes of dense reconstruction, with concrete advice: more overlap, walk around the object, one object only, avoid plain or shiny surfaces. A limited result continues with a warning.

**Blocked by:** 04 (stop at the step that failed)

**Status:** needs-triage

- [ ] Counts are read from the sparse model that camera alignment writes
- [ ] Starting thresholds: under 70% of photos aligned or under 500 points is poor; under 90% or under 2,000 points is limited; tuned on our test sets
- [ ] Poor stops with advice; limited warns and continues; good shows the counts
- [ ] Checked on the Sceaux Castle set (good) and the rims set (poor)

**Source:** sdawka `capture_diagnostics` reads the counts from the headers of `images.bin` and `points3D.bin`; `b876941` adapts it to the folder layout `global_mapper` writes.

**Size:** about half a day.
