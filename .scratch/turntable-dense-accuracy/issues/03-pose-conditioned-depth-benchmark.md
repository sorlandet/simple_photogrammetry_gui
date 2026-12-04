# 03 — Benchmark pose-conditioned depth against OpenMVS

**Status:** ready-for-agent

**Type:** research

## Question

Does Depth Anything 3 with the saved turntable poses produce more accurate and complete depth on the wheel than the current OpenMVS configuration?

Compare depth estimators first, then compare fused clouds using one shared fusion method. Use the same views, poses, evaluation regions, and coordinate system for both branches.

## Evidence to collect

- [ ] Read the Depth Anything 3 paper and the authors’ implementation. Record the pose and intrinsics inputs, their coordinate conventions, depth scale and alignment behavior, model weights, and requirements for a reproducible run. [Depth Anything 3, ICLR 2026](https://arxiv.org/abs/2511.10647)
- [ ] Review MVSAnywhere as a second candidate for posed multi-view depth. Record its available baseline settings and the strengths and limits of its published geometry evaluations. [MVSAnywhere, CVPR 2025](https://openaccess.thecvf.com/content/CVPR2025/papers/Izquierdo_MVSAnywhere_Zero-Shot_Multi-View_Stereo_CVPR_2025_paper.pdf)
- [ ] Verify the posed inference path on a small angular subset. Record any resizing, intrinsics scaling, and depth-scale alignment before comparing maps. Estimate any required alignment from training data only.
- [ ] Run the [shared benchmark](01-rotation-flow-fusion.md#shared-benchmark). Report per-view depth error, cloud accuracy on tracked spokes, coverage, and false occupancy in gaps. Break down results by region as well as for the full face. [Martine geometry benchmark, 2026](https://arxiv.org/abs/2611.11602)
- [ ] Keep links, tested versions, exact run commands, runtime and memory, and results in this card.

## Comments

**2026-12-04.** OpenMVS is the measured baseline. Depth Anything 3 and MVSAnywhere have yet to be evaluated on `ssr-5`. The first comparison should isolate the depth estimator before adding motion weights or RGB free-space constraints.

**2026-12-04. Practitioner and maintainer findings.**

- DA3 users reported misalignment between batches with supplied poses and `align_to_input_ext_scale=True`. Two users also reported an alignment error with a pair of views. Start with a single small batch with varied azimuths and a pose-capable multiview checkpoint. Check depth scale against the triangulated spoke references. If the run must be split, measure depth disagreement on overlapping views before fusion. [DA3 #64](https://github.com/ByteDance-Seed/Depth-Anything-3/issues/64) · [DA3 #241](https://github.com/ByteDance-Seed/Depth-Anything-3/issues/241)
- A DA3 user reproduced a missing camera encoder when passing poses to `da3metric-large`. For the benchmark, record the exact checkpoint, confirm the camera-conditioned path ran, and require saved world-to-camera matrices and intrinsics for the evaluated views. A fallback to an unposed model would be a separate experiment. [DA3 #188](https://github.com/ByteDance-Seed/Depth-Anything-3/issues/188) · [DA3 API contract](https://github.com/ByteDance-Seed/Depth-Anything-3/blob/main/docs/API.md)
- A DA3 user reported a 896 × 1596 depth map from a 900 × 1600 image even with `process_res=1600`. The OpenMVS maintainer confirmed that imported depth maps must match the image size at the scene’s working resolution. Save depth, processed intrinsics, and the actual resize or crop transform. Check projected spoke-edge coordinates on the target grid before comparing depth maps and feeding them into the same fusion configuration. [DA3 #43](https://github.com/ByteDance-Seed/Depth-Anything-3/issues/43) · [OpenMVS #1014](https://github.com/cdcseacave/openMVS/issues/1014)
- The author of the merged MPS fix reported an end-to-end run on macOS after a float32 change. Use the small posed batch to log peak memory, model, resolution, device, and runtime on the target Mac before estimating the cost of all 72 views. The reports above provide setup checks. The same-data accuracy comparison on the wheel remains to be measured. [DA3 PR #26](https://github.com/ByteDance-Seed/Depth-Anything-3/pull/26)

**2026-12-04. Shared evaluation inputs.** The two Dense folds now have manual spoke and opening annotations for frames 10, 12, 14 and 63, 65, 67. For a cloud comparison, reuse the split and kept input views and score only the reserved RGB frames. First compare DA3 and OpenMVS with the same fusion settings and no RGB free-space filtering. Report raw depth agreement separately on the available triangulated tracks. [Holdout setup](01-rotation-flow-fusion.md#comments) · [RGB control runs](02-rgb-free-space-depth.md#comments)

### Camera calibration A/B on ssr-5

**2026-12-05.** Compared the saved `SIMPLE_PINHOLE` (`f=1536 px`), a fitted pinhole, `SIMPLE_RADIAL` with the saved focal length, and `SIMPLE_RADIAL` with fitted focal length. All variants held the saved 72 world-to-camera poses and shared principal point fixed. For each fold, kept SIFT pairs only when both endpoints were in the training set or both were in the reserved sector. Used the same frozen verified correspondences across models, a cap of 128 samples per training pair, equal pair weighting, and a Cauchy loss with a 2 px scale on the pixel-space Sampson residual. The two folds had 232/32 and 240/24 training/held-out pairs. The saved poses came from the full recording. The held-out comparison therefore evaluates calibration and Dense conditional on these poses. [Projection model](https://colmap.github.io/cameras.html#projection) · [Fit script](../experiments/camera-calibration/calibrate.py)

Both joint fits reached `f=1075.2 px`, the lower focal bound. Every radial fit reached `k=-0.30`, the lower radial bound, including the tests with a fixed focal length. At the 95th percentile training feature radius (about 381 px), the joint model moves the projected radius about 14.3 px and the fixed-focal radial model moves it about 7.0 px. OpenCV reproduced the fitter’s radial projection on the observed keypoints. The furthest observed keypoint was 509 px from the principal point, within the joint model’s 756 px monotonic radius. Restricting training to matches within 4 px of the baseline epipolar geometry and with image motion above 3 px gave focal estimates of 1426 and 1292 px. Excluding individual 60° training blocks after this restriction moved them across 1075–2323 px and the radial coefficient remained at its bound. The sweep establishes sensitivity to training data and constraints. [Sensitivity script](../experiments/camera-calibration/sensitivity.py)

Ran eight fresh OpenMVS CPU depth and fusion jobs with the same view lists, masks, settings and fusion prior weight 4. For the radial variants, resampled the RGB and binary masks onto a matching 1280 × 720 pinhole grid using the fitted radial model. Validated that the 61 and 63 depth maps in the two folds used training frames only, including their stereo neighbor IDs. Scored the clouds on the original distorted RGB coordinate grid at 640 × 360, using the same 1.5 px coverage radius. Depth P90 is the frontmost absolute residual against the same paired RGB tracks triangulated under each candidate camera. Every variant retained the same 11 and 25 probes. [Dense runner](../experiments/camera-calibration/dense.py) · [Scorer](../experiments/camera-calibration/score.py)

| Held-out sector | Camera | Spoke pixels supported | Opening pixels occupied | Depth P90, scene units |
| --- | --- | ---: | ---: | ---: |
| 30–80° | Saved pinhole | 3,538 / 3,644 | 1,087 / 1,568 | 0.07430 |
| 30–80° | Fitted pinhole | 3,606 / 3,644 | 1,203 / 1,568 | 0.07732 |
| 30–80° | Radial, saved focal | 3,577 / 3,644 | 1,158 / 1,568 | 0.07387 |
| 30–80° | Radial, fitted focal | 3,628 / 3,644 | 1,044 / 1,568 | 0.08638 |
| 300–350° | Saved pinhole | 4,500 / 4,535 | 1,747 / 2,339 | 0.08887 |
| 300–350° | Fitted pinhole | 4,489 / 4,535 | 1,456 / 2,339 | 0.11913 |
| 300–350° | Radial, saved focal | 4,478 / 4,535 | 1,751 / 2,339 | 0.09552 |
| 300–350° | Radial, fitted focal | 4,465 / 4,535 | 1,418 / 2,339 | 0.12032 |

At the saved focal length the radial model occupied 71 and 4 more opening pixels. With focal length fitted jointly it occupied 43 and 329 fewer than the new saved-pinhole runs, with depth P90 higher by about 16% and 35%. On the individual held-out RGB spoke tracks, the reprojection P90 for the joint fit changed from 0.93 to 0.81 px and from 0.64 to 0.70 px. The archived saved-pinhole controls gave 1,108 and 1,508 occupied opening pixels, showing that run-to-run variation matters particularly in the second fold. Keep the saved camera model as the control and measure with external calibration or captures with more varied viewpoints before adopting a fitted radial term.

Reproduce from the repo root. The default project is `ssr-5` and OpenMVS defaults to the macOS tools directory. Set `SPG_LENS_PROJECT` or `SPG_OPENMVS_BIN` to override them. The project needs `temp/colmap_features/database.db` from **Cameras → COLMAP**, the saved capture, prepared views and masks, and the undistorted pinhole workspace. `SPG_LENS_PRIOR` optionally points to the older holdout directory containing `final` and `sector-300`.

```bash
export SPG_LENS_WORK=/private/tmp/ssr5-camera-calibration
export OPENBLAS_NUM_THREADS=1
scripts=.scratch/turntable-dense-accuracy/experiments/camera-calibration
python3 "$scripts/calibrate.py"
python3 "$scripts/sensitivity.py"
python3 "$scripts/dense.py"
python3 "$scripts/score.py"
```

### Axis-constrained bundle adjustment on ssr-5

**2026-12-05.** In each fold, adjusted just three shared orbit parameters (tilt, roll, and the azimuth of the camera-to-axis displacement) and the 3D coordinates of training landmarks. The recorded angles, intrinsics, camera radius and height in the orbit coordinates stayed fixed. A zero update reproduces all saved rotations within the precision of the exported quaternions and all saved translations. Baseline and constrained fits both optimize the same landmark coordinates using a 2 px soft-L1 loss. [Orbit solver](../experiments/axis-bundle-adjustment/axis_ba.py)

Built tracks exclusively from training-to-training COLMAP links. Required at least three views spanning 8° and accepted links with no more than 4 px of initial Sampson error and more than 3 px of image motion. Track merging allows one feature per frame. Held-out observations were used only for evaluation, and each required consistent links to at least two training observations. An additional 11 and 25 independently measured RGB probe pairs each used two held-out frames. The angles came from the original recording, so the test evaluates the orbit adjustment conditional on those saved angles. [Fit and evaluation](../experiments/axis-bundle-adjustment/compare.py)

| Held-out sector | Training tracks | Held-out observations | Tilt / roll / bearing update | Held-out track P90, 1280 px grid | Independent RGB pair P90, 640 px grid |
| --- | ---: | ---: | --- | --- | --- |
| 30–80° | 2,183 | 164 | −1.54° / −1.59° / −0.28° | 7.37 → 4.74 px | 0.93 → 0.33 px |
| 300–350° | 2,446 | 154 | −1.62° / −0.62° / −0.39° | 3.97 → 3.50 px | 0.64 → 0.60 px |

The held-out track medians were 2.86 → 2.45 px and 1.34 → 1.78 px. The reduced three-parameter Hessian had positive eigenvalues in both folds and condition numbers about 177 and 166. Removing an extra 150–200° sector from fitting changed the tilt updates to −1.70° and −1.79° and retained lower held-out P90 within each fit’s common observations. The tilt correction was more consistent across the two folds than the roll correction.

Rebuilt OpenMVS maps and fused clouds with held-out frames excluded from map reference and neighbor IDs. The Dense input images, masks, intrinsics, neighbor selection and fusion prior weight stayed fixed. The score projects the frontmost cloud depth from one reserved RGB probe into its matching reserved frame and measures pixel error against the tracked RGB endpoint. All 11 and 25 probes remained available for both treatments and repeats. [Dense runner](../experiments/axis-bundle-adjustment/dense.py) · [Dense scorer](../experiments/axis-bundle-adjustment/score_dense.py)

| Sector | Camera poses | Spoke pixels supported | Opening pixels occupied | Frontmost RGB transfer median / P90 |
| --- | --- | ---: | ---: | --- |
| 30–80° | Saved | 3,598 / 3,644 | 1,146 / 1,568 | 4.57 / 6.31 px |
| 30–80° | Saved, repeat | 3,538 / 3,644 | 1,087 / 1,568 | 4.47 / 5.85 px |
| 30–80° | Axis BA | 3,626 / 3,644 | 1,108 / 1,568 | 1.57 / 4.80 px |
| 30–80° | Axis BA, repeat | 3,546 / 3,644 | 1,010 / 1,568 | 3.93 / 15.89 px |
| 300–350° | Saved | 4,508 / 4,535 | 1,774 / 2,339 | 4.41 / 7.40 px |
| 300–350° | Saved, repeat | 4,500 / 4,535 | 1,747 / 2,339 | 4.73 / 6.94 px |
| 300–350° | Axis BA | 4,496 / 4,535 | 1,787 / 2,339 | 3.10 / 4.86 px |
| 300–350° | Axis BA, repeat | 4,487 / 4,535 | 1,713 / 2,339 | 3.56 / 11.52 px |

The repeat with adjusted poses retained the improvement in Dense median error. Its frontmost P90 exceeded both saved-pose runs in each fold. To locate the difference, ran fusion again on each of the four adjusted-pose depth-map sets with the same flags and a fresh output filename. The map hashes stayed fixed during fusion, and point counts and RGB-transfer scores reproduced exactly. Independently estimating depth at identical adjusted poses changed the hashes of all 61 and 63 maps. The evidence supports continuing to evaluate the constrained pose model before adopting it for Dense.

Reproduce from the repo root with the masked COLMAP feature database and the saved `ssr-5` capture and poses. Set `SPG_OPENMVS_BIN` to the installed OpenMVS directory. The files under the run directory are experimental outputs.

```bash
export OPENBLAS_NUM_THREADS=1
project_dir="$HOME/Documents/Simple Photogrammetry/ssr-5"
run_dir="$(mktemp -d /private/tmp/ssr5-axis-ba.XXXXXXXX)"
scripts=.scratch/turntable-dense-accuracy/experiments/axis-bundle-adjustment
python3 -m unittest discover -s "$scripts"
python3 "$scripts/compare.py" "$project_dir" "$run_dir"
python3 "$scripts/compare.py" "$project_dir" "$run_dir/stability" --extra-holdout 150
python3 "$scripts/dense.py" "$project_dir" "$run_dir" "$SPG_OPENMVS_BIN" fixed axis
mkdir "$run_dir/repeat"
ln -s "$run_dir/30" "$run_dir/repeat/30"
ln -s "$run_dir/300" "$run_dir/repeat/300"
python3 "$scripts/dense.py" "$project_dir" "$run_dir/repeat" "$SPG_OPENMVS_BIN" axis
python3 "$scripts/score_dense.py" "$project_dir" "$run_dir" --repeat-axis "$run_dir/repeat"
```

Pass `--repeat "$earlier_calibration_run_dir"` to score the saved-pose repeats from the previous calibration benchmark.
