# 06: Learned feature matching

**What to build:** A third matching choice in Settings, next to the photo and video options, that makes COLMAP use learned features (ALIKED) and the LightGlue matcher instead of SIFT. It can align photo sets where SIFT fails, at the cost of speed. Our Homebrew COLMAP 4.2.1 already supports it (linked with ONNX Runtime 1.32); the models download on first use and are checksum-pinned.

**Blocked by:** None (can start immediately)

**Status:** done

- [x] Saved like the other settings, with help text that says it is slower on the CPU but more robust
- [x] Extraction uses feature type `ALIKED_N16ROT` and matching uses `ALIKED_LIGHTGLUE`, with GPU options off on macOS
- [x] The first run says the models are downloading; a failed download is reported, never silently replaced by SIFT
- [x] Measured against SIFT on the Sceaux Castle and uCO3D wheel sets (time, photos aligned), with results noted in this ticket

**Source:** sdawka `d0e03d5`. Its extra step, matching neighbouring photos first and then "bridging" groups that stayed disconnected, is a possible follow-up. Don't copy its forcing of one shared camera for every photo. COLMAP also offers `SIFT_LIGHTGLUE` and `LOMA_*` types.

**Size:** about half a day plus measurements.

## Comments

**2026-12-02, done.** Settings gains a third Photo matching choice, Learned features. It is saved with the other settings. The help text says it is slower on the CPU, but more robust, and that ALIKED and LightGlue replace SIFT. Extraction passes `--FeatureExtraction.type ALIKED_N16ROT`. Matching stays exhaustive and passes `--FeatureMatching.type ALIKED_LIGHTGLUE`. On macOS both GPU flags are 0 even when the GPU switch is on. The first run, when `~/.cache/colmap` lacks the pinned model files, shows "Downloading feature models" and writes that the next run reuses them. If COLMAP reports a failed download or a bad checksum, the job stops with that reason. It does not run the step again as SIFT.

Checked with `flutter test test/feature_matching_test.dart test/settings_dialog_test.dart test/app_settings_test.dart test/pipeline_steps_test.dart` (27 passed). The window was not opened.

Measured on the original photos with Homebrew COLMAP 4.2.1, GPU off, all cores. Time is extraction, exhaustive matching, view-graph calibration and global mapping.

| Set | Photos | SIFT | ALIKED + LightGlue |
|---|---|---|---|
| Sceaux Castle | 11 | 11 aligned, 7,786 points, 14 s | 11 aligned, 2,514 points, 26 s |
| uCO3D wheel 123-9214-2397 | 62 | 62 aligned, 9,757 points, 22 s | 62 aligned, 7,942 points, 11 min 56 s |
| uCO3D wheel 19-28244-84458 | 58 | 56 aligned, 1,133 points, 13 s | 58 aligned, 1,725 points, 3 min 36 s |

On the second wheel set SIFT left two photos out. Learned matching placed all 58. It is much slower on the CPU, and it produces fewer points than SIFT when SIFT already places every photo.

**2026-12-04, upstream feature documentation review.** The online guide reports COLMAP 4.3.0.dev0. The macOS helper resolves to Homebrew COLMAP 4.2.1. Its `feature_extractor --help` lists `LomaExtraction` options, and `sequential_matcher --help` lists the `LomaMatching.r_model_path` option. The local help exposes no FlexGlue options. LoMa model inference was outside this check. The guide describes `LOMA_B` paired with rotation-augmented `LOMA_R`. For a comparison against SIFT or ALIKED, use the same masked input images and pair list, and create a fresh database for each extractor/matcher combination. [COLMAP feature extraction and matching](https://colmap.github.io/features.html)

The current `ssr-5` job used `turntable_poses.py` for camera placement and COLMAP for image undistortion. Its `temp/database.db` is zero bytes. In the COLMAP source tab, the job log and saved sparse camera files can identify this path. For jobs with matching results, use SQLite `keypoints` and `two_view_geometries` to report detected features and geometrically verified pairs. [COLMAP database format](https://colmap.github.io/database.html#matches-and-two-view-geometries)
