# 02: Keep Brush snapshots and cache out of the output folder

**What to build:** After Gaussian splatting, the output folder holds the final splat and nothing else from Brush. Today Brush saves a snapshot every 5,000 steps (its default), so a 30,000-step run leaves six PLY files, about 200 MB more than the result, plus a `target/autotune` folder with its GPU kernel tuning cache. Export only the final step, and run Brush from a working folder under the app's cache, so the tuning cache is kept and reused by later runs.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] A 30,000-step run leaves only `export_30000.ply` from Brush in the output folder
- [x] The autotune cache lives under the app's cache folder and the next run reuses it
- [x] The training progress bar and ETA still work
- [x] Open question settled: offer a setting to keep intermediate snapshots, or not

**Source:** sdawka `76288f5` moves Brush's working directory away from the artifacts for the same reason. Verified on our run `~/Downloads/spg-testdata/splat-out-2` (407 MB folder: six snapshots and `target/autotune`). Brush 0.3.0 has `--export-every` and `--export-name`.

**Size:** about an hour.

## Comments

**2026-12-02, done.** Brush gets `--export-every` equal to the step count and runs from `brush/` in the app's cache folder. Checked with the real Brush 0.3.0: a 200-step run with `--export-every 200` still writes `export_200.ply`, and `target/autotune` lands in the working folder. A real 300-step job on Sceaux Castle left only `temp` and `export_300.ply` in the output folder. Decided not to add a "keep snapshots" setting for now.
