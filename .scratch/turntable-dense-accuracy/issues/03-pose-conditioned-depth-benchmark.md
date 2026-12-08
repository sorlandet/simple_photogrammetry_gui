# 03 — Benchmark pose-conditioned depth against OpenMVS

**Stage:** in-progress

**Status:** ready-for-agent

**Next:** Оставить текущих соседей OpenMVS в приложении. Не продолжать подбор углов по этой записи SSR. Проверку строгой экстракции на потоке приложения вести в 01, к сравнению источников глубины вернуться на отдельной записи.

**Type:** research

## Question

Do Depth Anything 3 or MVSAnywhere, given the saved turntable poses, produce more accurate and complete depth on the wheel than the current OpenMVS configuration?

Compare depth estimators first, then compare fused clouds using one shared fusion method. Use the same views, poses, evaluation regions, and coordinate system for both branches.

## Evidence to collect

- [x] Read the Depth Anything 3 paper and the authors’ implementation. Record the pose and intrinsics inputs, their coordinate conventions, depth scale and alignment behavior, model weights, and requirements for a reproducible run. [Depth Anything 3, ICLR 2026](https://arxiv.org/abs/2511.10647)
- [x] Review MVSAnywhere as a second candidate for posed multi-view depth. Record its available baseline settings and the strengths and limits of its published geometry evaluations. [MVSAnywhere, CVPR 2025](https://openaccess.thecvf.com/content/CVPR2025/papers/Izquierdo_MVSAnywhere_Zero-Shot_Multi-View_Stereo_CVPR_2025_paper.pdf)
- [x] Verify the posed inference path on a small angular subset. Record any resizing, intrinsics scaling, and depth-scale alignment before comparing maps. Estimate any required alignment from training data only.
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

**2026-12-05.** In each fold, adjusted just three shared orbit parameters (tilt, roll, and the azimuth of the camera-to-axis displacement) and the 3D coordinates of training landmarks. The recorded angles, intrinsics, camera radius and height in the orbit coordinates stayed fixed. A zero update reproduces all saved rotations within the precision of the exported quaternions and all saved translations. Baseline and constrained fits both optimize the same landmark coordinates using a 2 px soft-L1 loss. [Orbit solver](../../../python/turntable_axis.py)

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

**Application integration.** **Cameras → COLMAP → Refine turntable poses** computes the 4 px variant after the masked SIFT database is ready. The fit on all 72 `ssr-5` views used 4,619 tracks and produced a tilt update of −1.495°. Its training reprojection P90 changed from 3.403 to 3.026 px. **Reconstruct with refined poses** creates a separate project with a fresh Dense workspace and begins at undistortion. The original camera model, Dense maps, and mesh stay available in the source project. The real `ssr-5` pipeline smoke test resumed at undistortion and reached **Mesh ready** in 48 seconds on macOS. [Pose job](../../../python/turntable_refine_poses.py) · [Project resume test](../../../test/refined_turntable_project_test.dart)

Pass `--repeat "$earlier_calibration_run_dir"` to score the saved-pose repeats from the previous calibration benchmark.

### Guided matching upstream of axis-constrained bundle adjustment

**2026-12-05.** Reused the original masked SIFT detections and pairs. COLMAP 4.2.1 reverified the raw matches using the saved poses at 2 and 4 px on separate database copies. Each orbit fit used links with both endpoints in its training set. The two variants and the original fit used the same shared intrinsics, orbit constraints, training split, and loss. The independent pose score uses the same 11 and 25 manually tracked RGB probe pairs at 640 × 360. Automatic held-out observations depend on the database and have different membership across variants. [Database preparation](../../fork-ideas/issues/16-turntable-background-masks.md#comments)

| Sector | Verified graph used for axis BA | Training tracks | Tilt change | Independent RGB pair P90 |
| --- | --- | ---: | ---: | ---: |
| 30–80° | Original | 2,183 | −1.54° | 0.328 px |
| 30–80° | Guided, 2 px | 3,472 | −1.28° | 0.433 px |
| 30–80° | Guided, 4 px | 3,885 | −1.52° | 0.327 px |
| 300–350° | Original | 2,446 | −1.62° | 0.603 px |
| 300–350° | Guided, 2 px | 3,587 | −1.44° | 0.605 px |
| 300–350° | Guided, 4 px | 3,970 | −1.70° | 0.611 px |

`model_comparer --alignment_error proj_center` compared all 72 cameras in each guided fit with the original axis-BA fit. Center errors after alignment were below 1.5 × 10⁻¹⁴ scene units. Rotation differences were constant around each turn, at 0.286° and 0.178° for 2 px and 0.138° and 0.088° for 4 px. Center agreement follows from the same radius, height, and measured angles. `errors.csv` and `errors_summary.txt` verify the exported camera geometry. The independent RGB probes evaluate its agreement with the images. [COLMAP CLI](https://colmap.github.io/cli.html#commands)

Rebuilt Dense twice per guided option with OpenMVS 2.4.0 (`8dad1e7`) and the existing settings. Verified that the map references and neighbors all came from the 61 or 63 training views. All 11 and 25 RGB probes were measurable in every run. Each cell below gives both repeats as a range.

| Sector | Poses | Spoke pixels supported | Opening pixels occupied | Frontmost transfer P90 |
| --- | --- | ---: | ---: | ---: |
| 30–80° | Saved | 3,538–3,598 / 3,644 | 1,087–1,146 / 1,568 | 5.85–6.31 px |
| 30–80° | Axis BA, original | 3,546–3,626 / 3,644 | 1,010–1,108 / 1,568 | 4.80–15.89 px |
| 30–80° | Axis BA, guided 2 px | 3,621–3,627 / 3,644 | 1,117–1,127 / 1,568 | 5.37–6.95 px |
| 30–80° | Axis BA, guided 4 px | 3,584–3,604 / 3,644 | 1,100–1,174 / 1,568 | 4.31–4.80 px |
| 300–350° | Saved | 4,500–4,508 / 4,535 | 1,747–1,774 / 2,339 | 6.94–7.40 px |
| 300–350° | Axis BA, original | 4,487–4,496 / 4,535 | 1,713–1,787 / 2,339 | 4.86–11.52 px |
| 300–350° | Axis BA, guided 2 px | 4,483 / 4,535 | 1,335–1,605 / 2,339 | 4.94–8.13 px |
| 300–350° | Axis BA, guided 4 px | 4,480–4,514 / 4,535 | 1,368–1,647 / 2,339 | 4.89–4.91 px |

The 4 px branch lowered dense transfer P90 relative to the saved poses in all four runs. Opening occupancy improved in the 300–350° fold, and varied within or slightly above the saved-pose range in the 30–80° fold. This makes 4 px the candidate for a second recording. The current benchmark shares one recording and one calibration across both sectors.

For each guided database copy, run the existing axis-BA commands above with an explicit database and fresh run directory. `original_run` is the previous original-match axis-BA run with both `*-fixed` branches. Reuse its unmodified fixed branches as the primary control.

```sh
python3 "$scripts/compare.py" "$project_dir" "$run_dir" --match-database "$guided_database"
for sector in 30 300; do
  ln -s "$original_run/$sector-fixed" "$run_dir/$sector-fixed"
  mkdir -p "$run_dir/$sector/compare-original"
  colmap model_comparer --alignment_error proj_center \
    --input_path1 "$original_run/$sector/sparse" --input_path2 "$run_dir/$sector/sparse" \
    --output_path "$run_dir/$sector/compare-original"
done
python3 "$scripts/dense.py" "$project_dir" "$run_dir" "$SPG_OPENMVS_BIN" axis
mkdir "$run_dir/repeat"
ln -s "$run_dir/30" "$run_dir/repeat/30"
ln -s "$run_dir/300" "$run_dir/repeat/300"
python3 "$scripts/dense.py" "$project_dir" "$run_dir/repeat" "$SPG_OPENMVS_BIN" axis
python3 "$scripts/score_dense.py" "$project_dir" "$run_dir" --repeat-axis "$run_dir/repeat"
```

### First posed DA3 depth comparison on ssr-5

**2026-12-05.** Ran `depth-anything/DA3-BASE` (`f4a6c9b3c95e41c82048423d3493a81ec3fa810e`, SHA-256 `e01067dc1659613083d9145a9a2547ccdbe6ccbbf83c4fe7b3e8a4e2bdae78b5`) with the authors' code at `3d835ec1a5802d64a8b8b15f817a1ab54809bfe4`. DA3 received eight 448 × 252 RGB images with the application’s refined world-to-camera matrices and shared intrinsics. Prepared both methods' RGB with OpenCV and propagated the resize using pixel centers. DA3 reported that it used supplied camera conditions. Its output pose matrices and intrinsics agreed with the inputs, and its output depth grid stayed 448 × 252. `align_to_input_ext_scale=True` aligned the depth via the authors' Umeyama camera alignment. OpenMVS `2.4.0` (`8dad1e7`) processed the same eight resized images and fixed poses with local neighbors, verified from the depth headers. This comparison scores raw depth on images included in both inputs. The full held-out cloud comparison remains open. [DA3 checkpoint](https://huggingface.co/depth-anything/DA3-BASE) · [Pose API](https://github.com/ByteDance-Seed/Depth-Anything-3/blob/3d835ec1a5802d64a8b8b15f817a1ab54809bfe4/docs/API.md) · [Benchmark script](../experiments/pose-conditioned-depth/pose_depth.py)

Re-triangulated the 36 manually tracked RGB pairs (22 observations from frames 12 and 17, 50 from 67 and 62) with those same poses. Both estimators had usable depth at all 72 sample rays. Used nearest sampling at each projected probe to preserve depth discontinuities at foreground edges. The values below are in scene units. The reference shares the recording's camera calibration and poses.

| Metric on 72 observations | OpenMVS | DA3-BASE |
| --- | ---: | ---: |
| Median absolute error | 0.0080 | 0.0809 |
| P90 absolute error | 0.0211 | 0.1140 |
| Median signed error | +0.0007 | +0.0809 |

Two CPU inferences produced identical depth and confidence arrays on the M4 Max. DA3 took 11.6 and 11.7 s per batch (excluding model loading), with 3.80 GiB peak process RSS in the repeat. OpenMVS depth estimation took 1.73 s with 115 MB peak RSS. DA3's median signed error varied from +0.021 to +0.113 across the four sampled views. A single DA3 scale fitted on the opposite probe pair gave factors of 0.9844 and 0.9720. The resulting P90 errors on the two evaluated pairs were 0.0659 and 0.0928 against OpenMVS at 0.0307 and 0.0194. Scale explained part of the error and transferred unevenly. Keep OpenMVS as the control. This result covers one checkpoint and one small batch from a single recording.

Reproduce with the full refined pinhole model from **Refine turntable poses** and the same `ssr-5` project. The working environment was Python 3.11.11, PyTorch 2.13.0, torchvision 0.28.0, OpenCV 5.0.0, and Hugging Face Hub 0.36.0. In the pinned DA3 checkout, move `from .colmap import export_to_colmap` from module scope in `src/depth_anything_3/utils/export/__init__.py` to the `elif export_format == "colmap"` branch. The raw-depth test writes NumPy arrays directly. The lazy import avoids loading a second OpenMP runtime from PyCOLMAP on macOS. The model weights, calls, and outputs use the same upstream API.

```sh
scripts=.scratch/turntable-dense-accuracy/experiments/pose-conditioned-depth
python3 -m unittest discover -s "$scripts"
python3 "$scripts/pose_depth.py" prepare "$project_dir" "$refined_sparse" "$run_dir" \
  10 12 15 17 61 62 65 67 --width 448
python3 "$scripts/pose_depth.py" openmvs "$run_dir" "$SPG_OPENMVS_BIN"
PYTHONPATH="$da3_dependencies:$da3_source/src" OPENBLAS_NUM_THREADS=1 \
  python3 "$scripts/pose_depth.py" infer "$run_dir" "$da3_weights" --device cpu
python3 "$scripts/pose_depth.py" score "$run_dir" "$refined_sparse"
```

### Paired DA3-BASE and OpenMVS holdouts with one fusion

Ran the first paired held-out Dense comparison on the original saved pinhole poses for `ssr-5`. Used the existing 30–80° and 300–350° splits. For each, chose six evenly spaced training positions along the remaining arc and took each position with its adjacent capture frames. Each estimator received the same 18 images at 448 × 252, the same camera grid, and the same camera extrinsics. All 36 OpenMVS DMap headers referenced only offered training views and listed the other two frames in the local triplet. DA3-BASE used all 18 images in one forward with supplied cameras and its camera-only scale alignment. The checkpoint hash and code revision match the [earlier paired run](#first-posed-da3-depth-comparison-on-ssr-5). This compares estimators under the same image budget, poses and fusion, but **not** identical stereo context. No holdout images went into depth estimation or fusion. [Runner](../experiments/pose-conditioned-depth/heldout_pose_depth.py) · [Per-view and paired metrics](../experiments/pose-conditioned-depth/heldout-pose-depth-results.json)

Ran both estimators with unmasked RGB and applied the same saved BRIA foreground mask after depth. Backprojected each valid depth, using the same wheel-coordinate safety volume `x,y ∈ [−1.1, 1.1]`, `z ∈ [−0.65, 0.45]` in scene units. Used the combined, subsampled positions from both methods only to choose a common TSDF lattice. Each TSDF field contains only its own measurements, with 30° sector averaging, 0.0075-unit voxels, a 0.06 half-band and observed-corner extraction. Did not use model confidence, PCL gating, RGB free-space trim, component filtering or textures. In a second pass restricted both sources to exactly the same valid pixels, with the same fixed lattice and original depth values. The meshes are controls for the estimator comparison, not the application's Baseline or Spoke protection profiles.

| Held-out sector and valid support | Paired TSDF depth P90, OpenMVS → DA3 | Mesh hits in labeled opening pixels | Mesh hits on labeled spokes |
| --- | ---: | ---: | ---: |
| 30–80°, native per estimator | 0.18204 → 0.03502 | 1,546 → 1,516 / 1,568 | 3,623 → 3,644 / 3,644 |
| 30–80°, same valid pixels | 0.18204 → 0.03502 | 1,546 → 1,512 / 1,568 | 3,623 → 3,644 / 3,644 |
| 300–350°, native per estimator | 0.05939 → 0.27909 | 2,171 → 2,339 / 2,339 | 4,532 → 4,535 / 4,535 |
| 300–350°, same valid pixels | 0.05939 → 0.25511 | 2,171 → 2,339 / 2,339 | 4,532 → 4,533 / 4,535 |

All 11 and 25 held-out probes have paired mesh depth respectively. In 30–80°, DA3 reduces the P90 without lowering the median error (0.02367 → 0.02440). In 300–350° both the median and the P90 are worse with DA3. The same-valid-pixel test does not remove that reversal. Before fusion, the closest projected cloud samples are also worse with DA3 on both folds (P90 0.05528 → 0.60186 and 0.10631 → 0.26855), even though the 30–80° frontmost P90 improves (0.24738 → 0.07665). Do not treat a single frontmost or fused score as a general win. Neither untrimmed fusion branch preserves most annotated openings. The probe sets are small and both folds come from one video. Keep OpenMVS as the control and check matched estimator context before evaluating an application change.

DA3 CPU inference took 44.63 s and 43.14 s with 3.59 and 3.86 GiB peak process RSS, excluding model loading from the timer. OpenMVS 2.4.0 (`8dad1e7`) logged 7.73 s and 12.18 s for map estimation and 121.88 MB and 142.39 MB peak resident memory. These are observations on the M4 Max, not isolated performance benchmarks. No application files or project stages were replaced.

```sh
suite=.scratch/turntable-dense-accuracy
scripts="$suite/experiments/pose-conditioned-depth"
python3 "$scripts/heldout_pose_depth.py" prepare "$project_dir" "$project_dir/temp/dense/sparse" \
  "$new_run" "$frozen_split"
python3 "$scripts/pose_depth.py" openmvs "$new_run" "$SPG_OPENMVS_BIN"
PYTHONPATH="$da3_dependencies:$da3_source/src" OPENBLAS_NUM_THREADS=1 \
  python3 "$scripts/pose_depth.py" infer "$new_run" "$da3_weights" --device cpu
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$scripts/heldout_pose_depth.py" audit \
  "$project_dir" "$new_run" "$fold_annotations" "$suite/ssr-5-spoke-tracks.json" "$new_run/tsdf"
# Repeat audit with a different mesh folder and --shared-support for the identical-pixel control.
```

### DA3 view context with matched and wide triplets

Reused the frozen input files and 448 × 252 calibration from both 18-view holdouts. Each DA3 local batch contains the same three images as the checked OpenMVS DMap neighbor sets, in their original 18-view input order. Observed the pinned official DA3 API's Umeyama alignment call without changing the return value or applying any new depth correction. Logged the divisor used by the API, native and input camera centers, ratios of corresponding camera-chord lengths, conditioning of the input camera centers, and fit residuals. No OpenMVS depth or withheld RGB track was used for scale. On 300–350° the independently repeated local DA3 runs gave identical depth arrays, and replaying the full 18-view batch with the same instrumentation reproduced the original maps exactly. [Context runner](../experiments/pose-conditioned-depth/da3_view_context.py) · [Camera alignment and held-out metrics](../experiments/pose-conditioned-depth/da3-view-context-results.json)

Both local contexts returned valid positive depths on every native pixel. But after official alignment, median depth ratios versus the 18-view batch were **1.43–1.82** per foreground view in 30–80° and **1.66–1.87** in 300–350°. Only 1,113 of 714,567 foreground depths backprojected inside the same wheel volume in 30–80°, and none of 713,973 did so in 300–350°. The former left a fragment covering 402 of 3,644 labeled spoke pixels and no paired track depth. The latter produces no mesh. Missing or barely reconstructed surfaces are not evidence that the windows are open. All 1,113 surviving points fall within the old active lattice, so removing the new points is not a lattice-boundary artifact. The regenerated OpenMVS controls match the prior meshes byte for byte.

For a separate control on 300–350°, kept the same 18 images and batch size of three, but grouped the same ordinal frame from alternating local triplets, making six widely spaced triplets. This changes the context inside DA3 and is not an OpenMVS-matched benchmark. Reused the exact prior TSDF lattice, BRIA masks, safety volume and extraction parameters. OpenMVS remained byte-identical. [Fixed context groups and replay scores](../experiments/pose-conditioned-depth/da3-view-context-results.json)

| DA3 context, sector 300–350° | Longest camera chord per batch, scene units | Official depth divisor | Front depth points in wheel volume | Held-out mesh depth P90 |
| --- | ---: | ---: | ---: | ---: |
| One group of 18 | 5.268 | 0.2689 | 702,429 | 0.27909 |
| Six local groups of three | 0.419–0.491 | 0.1510–0.1651 | 0 | unavailable |
| Six wide groups of three | 5.101–5.127 | 0.2611–0.2633 | 688,956 | 0.24871 |

The smaller three-view batch is not sufficient by itself to explain the failure. For the local triplets in this fold, before dividing by the official scale, the reconstructed native-depth ratios are only **1.01–1.06** relative to the full context. These native units are not an independent depth reference. The large change appears mostly at the camera-based scaling step. The short input arcs have centered camera `σ₂/σ₁` of about 0.023–0.026, versus 0.743–0.758 for wide triplets. Small residuals on the same three short-arc cameras are not a check of recovered depth accuracy. This experiment changes which views provide context and does not isolate camera layout from the resulting image evidence.

Wide triplets recover all 25 paired probes and leave 686,311 of their 688,956 in-volume points within the old active lattice. The unfused **frontmost** P90 goes from 0.30992 with the full DA3 batch to **0.05684** with wide triplets, but the **nearest projected sample** P90 worsens from 0.26855 to 0.46986. With fixed TSDF, DA3 mesh P90 remains worse than OpenMVS at **0.24871 vs 0.05939** and covers all 2,339 labeled opening pixels. The wider baseline restores scale and some raw front-layer accuracy on this fold but does not solve the mesh. Do not promote local or wide DA3 to the app pipeline. Compare the same ray before and after fusion on frozen wide-triplet maps before considering any new filtering. The comparison still uses one recording.

```sh
suite=.scratch/turntable-dense-accuracy
scripts="$suite/experiments/pose-conditioned-depth"
PYTHONPATH="$da3_dependencies:$da3_source/src" OPENBLAS_NUM_THREADS=1 \
  python3 "$scripts/da3_view_context.py" "$run_dir" "$da3_weights" "$run_dir/da3-local.npz"
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$scripts/heldout_pose_depth.py" audit \
  "$project_dir" "$run_dir" "$fold_annotations" "$suite/ssr-5-spoke-tracks.json" \
  "$run_dir/tsdf-local" --da3-maps "$run_dir/da3-local.npz"
# Use --spread and distinct output paths for the wide control, or --full to log the original 18-view scale.
```

### Trace the wide-triplet front layer through the frozen TSDF

Replayed the same 25 held-out frame-67 spoke probes in the 300–350° fold. Preserved the OpenMVS control, wide-triplet DA3 depths, and exact 311 × 311 × 166 integration lattice with 8,161,244 active vertices. Recorded the source image, pixel, and XYZ of the minimum-Z raw point inside the existing 1.5 px radius. Traced both the original annotation ray and the ray through the exact projected raw point. Matched all central first mesh hits to the scoring raster, and reproduced the archived unfused and mesh P90s. Traversed exact lattice-cell intervals and replayed the production sector-band accumulator on their corners. The ±0.02 scene-unit window is an analysis interval around the saved point, not a modification to fusion. A sign-changing cell is not by itself a ray/triangle hit. [Per-ray witnesses and lattice trace](../experiments/pose-conditioned-depth/tsdf-ray-trace-results.json)

| Method | Unfused frontmost P90 | First mesh hit P90 | First mesh hit on the raw-point ray P90 |
| --- | ---: | ---: | ---: |
| OpenMVS | 0.32854 | 0.05939 | 0.05267 |
| DA3 wide triplets | 0.05684 | 0.24871 | 0.23880 |

The DA3 first mesh hit lies 0.051–0.271 units behind the raw witness on the annotation ray (median 0.086). It also lies behind all 25 witnesses on the exact raw-point ray, with median shift 0.081. **All eight corners of the cell containing each raw witness are observed and strictly positive**, on both rays at that depth. On 24 of 25 probes every cell crossed within the small witness window is observed and has no sign change. The other probe crosses mixed-sign cells in the window but the ray does not hit any of their triangles there. At the exact raw witness, 19 of 25 probes have no negative in-band depth residual more negative than −0.00001. The view sample lists show why a minimum-depth point can exist without a nearby zero crossing in the averaged field. This is not missing lattice coverage, and it is not explained by the 1.5 px neighborhood alone. It does not establish that the minimum projection is the physical surface. OpenMVS shows the opposite accuracy tradeoff and benefits from its deeper TSDF hits on this same probe set.

All 2,339 labeled opening pixels have a DA3 mesh hit. For the **168** pixels hit only by DA3, **107** first hits lie within the previously used face-height band (world Z 0.02–0.23) and **61** below it. For each of the 29 eight-connected DA3-only regions, picked the pixel nearest its centroid and the nearest shared-hit pixel as a control. Seventeen of these DA3-only representatives have no two nonadjacent in-band sectors at the hit point. Point-level support is distinct from the eight-corner extraction test. A hit inside an opening may be a rear surface, not necessarily a front bridge. [Projections and source-sector diagnostics](../experiments/pose-conditioned-depth/tsdf-ray-trace-results.json)

**Extraction-only ablation.** Replayed the same TSDF field with the existing stricter policy that requires two nonadjacent sectors at each of the eight corners. It changes no depth, view weighting, voxel coordinates, or band. Opening hits drop **2,339 → 1,795**, and spoke hits **4,535 → 4,515**. All 25 probe first-hit depths are exactly the same. The permissive extraction mask accounts for some covered windows, but stricter extraction cannot restore a missing near-layer zero of the fused field. Keep the ablation separate from the app and inspect multiview support for a distinct front layer before changing averaging. Results remain specific to one recording and one held-out sector.

```sh
suite=.scratch/turntable-dense-accuracy
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$suite/experiments/pose-conditioned-depth/tsdf_ray_trace.py" \
  "$project_dir" "$run_dir" "$run_dir/da3-wide-triplets.npz" "$run_dir/tsdf-wide-triplets" \
  "$suite/ssr-5-sector-300-annotations.json" "$suite/ssr-5-spoke-tracks.json" \
  "$run_dir/report-wide-triplets.json" --strict-mesh "$new_output_dir/da3-strict.ply"
```

### Confirm separate depth modes before TSDF averaging

Scanned each held-out ray through the same fixed wheel bounds at quarter-voxel steps (0.001875 scene units). The intersections come from the **training** depth maps before fusion. For each source camera, bracketed a zero of sampled depth minus camera Z. The four pixels of each bilinear stencil must all be valid, with a depth span no larger than the existing TSDF half-band (0.06). The zero search does not cross a masked sample, a jump between stencils, or a multi-pixel step. Excluded stencils remain missing evidence, including at spoke edges or occlusions. This test can find consistent depth hypotheses, but cannot show that all hypotheses are real surfaces.

A ray depth needs a pair of intersections within one integration voxel (0.0075 in held-out camera Z), from nonadjacent 30° sectors and different inference triplets. OpenMVS groups come from the checked DMap neighbors and DA3 groups from the saved alignment metadata. When confirming a raw minimum-depth witness, repeated the check on its **exact** subpixel ray, excluding all three frames from the selected point's own inference triplet. Also recorded the two-voxel sensitivity separately. Separate batches still share the same recording and camera model.

For the two-layer replay, kept the original TSDF hit unless it belongs to a corroborated far interval and there is an earlier corroborated interval with a gap of at least two voxels. The near and far depths must have corroborating sector pairs from four distinct triplets. The rule uses no reference depth and leaves empty rays unchanged. After selection, scored the first depths against the reserved RGB-triangulated tracks. This is a local ray replay, not a new mesh or an opening-coverage score.

Ran the fixed rule on both sectors. The 300–350° fold reuses its frozen wide maps. For the transfer check at 30–80°, ran the same fixed wide-triplet grouping with the same checkpoint and pose inputs. The latter used 18.85 s of measured CPU inference and 2.82 GiB peak process RSS (`torch 2.13.0`). OpenMVS meshes remained byte-identical to the previous controls in both folds. [Runner](../experiments/pose-conditioned-depth/depth_ray_layers.py) · [30–80° replay](../experiments/pose-conditioned-depth/depth-ray-layers-30-results.json) · [300–350° replay](../experiments/pose-conditioned-depth/depth-ray-layers-300-results.json)

| Sector and estimator | Exact raw witnesses confirmed without the source triplet (1 voxel / 2 voxels) | Replay overrides on annotated spoke rays | Paired mesh depth P90 before → after |
| --- | ---: | ---: | ---: |
| 30–80°, OpenMVS | 0 / 0 of 11 | 0 / 11 | 0.18204 → 0.18204 |
| 30–80°, DA3 wide | 0 / 0 of 11 | 0 / 11 | 0.07489 → 0.07489 |
| 300–350°, OpenMVS | 0 / 1 of 25 | 2 / 25 | 0.05939 → 0.05939 |
| 300–350°, DA3 wide | 6 / 15 of 25 | 8 / 25 | 0.24871 → 0.17592 |

In 300–350°, all eight DA3 changes reduced error, but the median remained 0.12063 and OpenMVS still had the lower P90. Only one DA3 raw witness depth had independent support on the **annotation** ray at the one-voxel tolerance, versus six on their exact witness rays. The override tests the nearer corroborated interval. It does not assume that interval coincides with the original minimum-depth point. In 30–80°, the wide DA3 mesh beats the local OpenMVS P90 but still trails the previously tested 18-view DA3 batch (0.03502), and the two-layer replay changes neither mesh's first depths.

Neither wide DA3 mesh leaves any original labeled opening pixel without a first hit. Already before TSDF, distinct DA3 depth modes appear on **16 of 37** representative DA3-only opening rays and **19 of 37** nearest shared-hit controls. The replay did not move any of those sampled hits. It cannot open the full windows, and the mere presence of two separated modes does not identify a spoke or a false bridge. Keep this a diagnostic and keep OpenMVS in the app. The two sectors share a recording, and the probe depths are triangulated in the saved calibration, not physical ground truth.

```sh
# Starting with the prepared split and its original 18-view DA3 and OpenMVS maps:
suite=.scratch/turntable-dense-accuracy
scripts="$suite/experiments/pose-conditioned-depth"
PYTHONPATH="$da3_dependencies:$da3_source/src" OPENBLAS_NUM_THREADS=1 \
  python3 "$scripts/da3_view_context.py" "$run_dir" "$da3_weights" "$run_dir/da3-wide-triplets.npz" --spread
export PYTHONPATH=python OPENBLAS_NUM_THREADS=1
python3 "$scripts/heldout_pose_depth.py" audit "$project_dir" "$run_dir" "$fold_annotations" \
  "$suite/ssr-5-spoke-tracks.json" "$run_dir/tsdf-wide-triplets" --da3-maps "$run_dir/da3-wide-triplets.npz" \
  > "$run_dir/report-wide-triplets.json"
python3 "$scripts/tsdf_ray_trace.py" "$project_dir" "$run_dir" "$run_dir/da3-wide-triplets.npz" \
  "$run_dir/tsdf-wide-triplets" "$fold_annotations" "$suite/ssr-5-spoke-tracks.json" \
  "$run_dir/report-wide-triplets.json" > "$run_dir/report-tsdf-ray-trace.json"
python3 "$scripts/depth_ray_layers.py" "$project_dir" "$run_dir" "$run_dir/da3-wide-triplets.npz" \
  "$run_dir/report-tsdf-ray-trace.json" "$fold_annotations"
```

**MVSAnywhere candidate.** The authors supply `mvsanywhere_hero` with the metadata-conditioned cost volume and `mvsanywhere_dot` as its simpler counterpart. Their custom COLMAP runner accepts sparse models, and the small demo exposes a direct reference/source image interface with poses and intrinsics, one refinement and 640 × 480 input. Start by verifying pose inversion and the resulting pixel grid against the same probe score. The demo selects CUDA. The paper uses RGB-D-derived reference meshes and a 5 cm threshold for its meshing F-score, which gives a different measure from the local spoke and opening probes. [Upstream runner and checkpoints](https://github.com/nianticlabs/mvsanywhere#-custom-data) · [Demo](https://github.com/nianticlabs/mvsanywhere/blob/main/simple_demo.py) · [Paper, §4.3](https://openaccess.thecvf.com/content/CVPR2025/papers/Izquierdo_MVSAnywhere_Zero-Shot_Multi-View_Stereo_CVPR_2025_paper.pdf#page=7)

### Matched-neighbor MVSAnywhere Hero on Apple CPU

Used the original 18 training images in each sector and the **two neighbors in each OpenMVS DMap header**, not the seven sources from the demo. The Hero feature volume combines the actual available sources and accepts two without duplication. Used the checkpoint's parameters with a strict state-dict load and set the decoder to 100% at inference as the upstream demo does. The checkpoint's saved training setting is 87.5%. Ran the original Hero forward on Apple arm64 CPU without its CUDA evaluation environment. The checkout and checkpoint are local research dependencies, outside the application. [Research license](https://github.com/nianticlabs/mvsanywhere/blob/5bd49bba0992aa56060e1aa3bb40b2150b04726f/LICENSE) · [Source aggregation](https://github.com/nianticlabs/mvsanywhere/blob/5bd49bba0992aa56060e1aa3bb40b2150b04726f/src/mvsanywhere/modules/view_agnostic_feature_volume.py#L366-L374)

Kept the 448 × 252 RGB content and padded two rows above and below to 448 × 256 for the ViT/DPT. Inverted COLMAP's world-to-camera pose and added 0.5 to the integer-center principal point plus the padding offset. Reused upstream backprojection and projection at matching resolution on all 36 saved cameras. The largest disagreement with the benchmark projection was **0.00017 px**, and the maximum camera-Z round-trip error was **4.8 × 10⁻⁷** scene units. Cropped the output to the original pixel grid without resizing. Saved native camera Z, model interval before and after one refinement, and cost-volume support. Did not use target depths to fit scale or mask the final estimates by cost-volume support. [Camera input conventions](https://github.com/nianticlabs/mvsanywhere/blob/5bd49bba0992aa56060e1aa3bb40b2150b04726f/hubconf.py#L108-L144) · [Upstream projection](https://github.com/nianticlabs/mvsanywhere/blob/5bd49bba0992aa56060e1aa3bb40b2150b04726f/src/mvsanywhere/utils/geometry_utils.py#L24-L93) · [Local runner](../experiments/pose-conditioned-depth/mvsanywhere_depth.py)

| Held-out sector and support | Mesh depth P90, OpenMVS → Hero | Mesh hits in labeled openings | Mesh hits on labeled spokes |
| --- | ---: | ---: | ---: |
| 30–80°, native per estimator | 0.18204 → 0.29367 | 1,546 → 1,483 / 1,568 | 3,623 → 3,644 / 3,644 |
| 30–80°, same valid pixels | 0.18204 → 0.25340 | 1,545 → 1,470 / 1,568 | 3,623 → 3,644 / 3,644 |
| 300–350°, native per estimator | 0.05939 → 0.33731 | 2,171 → 2,290 / 2,339 | 4,532 → 4,535 / 4,535 |
| 300–350°, same valid pixels | 0.05939 → 0.29237 | 2,163 → 2,235 / 2,339 | 4,532 → 4,535 / 4,535 |

All 11 and 25 spoke probes had paired mesh depths. Hero covers the labeled spokes in projection but has worse median and P90 depth errors in both folds, including with identical valid pixels. In 30–80° it frees 63 native-support opening pixels (75 with identical support); in 300–350° it adds 119 opening hits (72 with identical support). The nearest unfused sample P90 is also worse in both folds, 0.05528 → 0.94474 and 0.10631 → 0.41668 with native support. Over 99.7% of Hero points in the safety volume are within the frozen active lattices. None of the 36 cropped depth maps had values within 5% of either final per-frame depth bound. The run shows no obvious clipping at those bounds or large losses at the lattice boundary. The OpenMVS native-control meshes were byte-identical to the prior controls. [Per-view intervals, raw and fused depth, and aligned-pixel ablation](../experiments/pose-conditioned-depth/mvsanywhere-heldout-results.json)

Apple arm64 CPU inference took 32.30 s and 34.28 s for the two 18-view folds, with a 2.08 GiB peak process RSS, excluding model loading from the timer. Used Python 3.11.11, PyTorch 2.13.0, torchvision 0.28.0, NumPy 2.4.3, Kornia 0.6.7, timm 1.0.31, Lightning 2.6.6, antialiased-cnns 0.3 and moviepy 1.0.3. The archive pins the upstream MVSAnywhere and DINOv2 revisions and the SHA-256 of the Hero checkpoint. No weights or upstream code are vendored. The negative result is for two local stereo sources and one recording, not for the authors' full seven-source setting.

```sh
# Use the pinned upstream source trees, the local Hero checkpoint,
# and the existing prepared and scored folds at $run_30 and $run_300.
suite=.scratch/turntable-dense-accuracy
scripts="$suite/experiments/pose-conditioned-depth"
PYTHONPATH="$mvs_deps:$mvs_source/src:$dinov2_source" OPENBLAS_NUM_THREADS=1 MPLBACKEND=Agg \
  python3 "$scripts/mvsanywhere_depth.py" "$hero_checkpoint" "$run_30" "$run_300"
# For each fold, use its existing annotations and a fresh output directory.
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$scripts/heldout_pose_depth.py" audit \
  "$project_dir" "$run_dir" "$fold_annotations" "$suite/ssr-5-spoke-tracks.json" "$mesh_dir" \
  --mvsanywhere-maps "$run_dir/mvsanywhere-hero.npz"
# Repeat the audit with --shared-support and a different mesh directory.
```

### Two OpenMVS stereo neighbors with a wider rotation baseline

Reused the same 18 training frames per fold, 448 × 252 pixel grid, saved poses and unmasked RGB estimator input. Each local replay kept the original neighbor file byte-for-byte. **Mixed** used the nearest frame from the original triplet and the nearest from outside it. **Wide** used the two nearest frames outside the original triplet. Distance was the shortest circular difference in capture phase, and ties used the frame name. This changes the relative angular baseline without adding reference views or stereo sources. The closest off-triplet frames in these frozen splits are already about 39° apart, so the run does not test a more moderate 10–20° baseline.

Each estimate started in a fresh directory and used the same installed OpenMVS 2.4.0 (`8dad1e7`), CPU, map resolution, and estimator flags as the saved control. The audit checked the DMap payload hashes, original camera calibration and the two listed source IDs on every reference map. No held-out view was used. Every branch fused on the same frozen TSDF lattice with the same BRIA mask, safety volume, and 0.0075 voxel and 0.06 half-band. Measured fresh local estimates as controls because identical OpenMVS flags and inputs did not reproduce the old depth arrays. [Trial runner](../experiments/pose-conditioned-depth/openmvs_neighbor_width.py) · [OpenMVS neighbor and depth options](https://github.com/cdcseacave/openMVS/blob/8dad1e7/apps/DensifyPointCloud/DensifyPointCloud.cpp#L148-L164)

| Held-out sector / two sources | Mesh depth P90, two fresh estimates | Unfused nearest-point P90 | Opening hits / labeled | Spoke hits / labeled |
| --- | ---: | ---: | ---: | ---: |
| 30–80° / local 4.5–10.8° | 0.240–0.298 | 0.030–0.052 | 1,416–1,480 / 1,568 | 3,640–3,644 / 3,644 |
| 30–80° / mixed 4.5–6.2° + 38.7–50.5° | 0.113–0.224 | 0.108–0.180 | 1,557–1,558 / 1,568 | 3,643–3,644 / 3,644 |
| 30–80° / wide 38.7–55.4° | 0.207–0.282 | 0.367–0.841 | 1,518–1,565 / 1,568 | 3,626–3,631 / 3,644 |
| 300–350° / local 4.5–10.6° | 0.131–0.206 | 0.079–0.093 | 2,048–2,190 / 2,339 | 4,527–4,533 / 4,535 |
| 300–350° / mixed 4.5–6.1° + 39.5–51.2° | 0.049–0.230 | 0.109–0.163 | 1,793–2,236 / 2,339 | 4,535 / 4,535 |
| 300–350° / wide 39.5–56.0° | 0.084–0.216 | 0.683–0.791 | 1,918–2,229 / 2,339 | 4,444–4,496 / 4,535 |

All trials retained all 11 / 25 paired mesh probes. The ranges above are the two observed runs, not confidence intervals. No map's depth array was exactly reproduced between independent estimates of the same policy. The original local anchors had a P90 of 0.18204 and 0.05939, and their replayed meshes matched the archived controls byte-for-byte. The mixed policy appeared to improve the 300–350° tail on its first run (0.04932), but the independent repeat gave 0.22995. It also made the unfused nearest-point P90 worse than each fresh local control in both sectors. The two wide neighbors consistently lost about 38–42% of in-volume cloud points relative to the fresh local runs and performed worse before fusion.

Restricting the first mixed run and the **original** local control to identical valid foreground pixels in the wheel volume did not change either method's P90 at displayed precision. It did change the opening counts: at 300–350°, the native mixed penalty of 65 extra hits became 20 fewer hits on shared pixels. Thus the apparent effect on windows depends on which depth samples survive. There is no stable improvement that justifies changing the app's neighbors. A narrower intermediate baseline on the complete masked frame set is the next useful comparison. [Per-view results, stored pairs, shared-support replay and repeat differences](../experiments/pose-conditioned-depth/openmvs-neighbor-width-results.json)

```sh
# For each previously prepared fold, in a fresh directory per estimate:
suite=.scratch/turntable-dense-accuracy
scripts="$suite/experiments/pose-conditioned-depth"
export PYTHONPATH=python OPENBLAS_NUM_THREADS=1
python3 "$scripts/openmvs_neighbor_width.py" "$run_dir" "$SPG_OPENMVS_BIN" "$trial_dir" mixed
python3 "$scripts/heldout_pose_depth.py" audit "$project_dir" "$run_dir" "$fold_annotations" \
  "$suite/ssr-5-spoke-tracks.json" "$trial_dir/tsdf" --openmvs-trial "$trial_dir"
# Use local or wide to change the pair, and use new directories for each repeat.
# Add --shared-support with a fresh mesh directory to restrict both methods to the same pixels.
```

### Moderate stereo baseline on the complete masked training arcs

Prepared the same reserved 30–80° and 300–350° sectors, now with all 61 and 63 remaining frames, respectively. Kept the local comparison at two sources per reference. **Local** keeps the nearest available frame and the nearest on the opposite side of the reference within the allowed arc, using the second nearest on the same side at an endpoint. **Moderate** keeps that first source and replaces the other with the nearest to 15° within 10–20°, preferring its original side. It leaves the local source in place only if there is no eligible alternative. **Moderate reversed** offers the same pair in the opposite file order. This controls for the assigned neighbor ranking, not for stochastic variation. Independently repeated each graph and order in fresh workspaces. [Trial and scoring runner](../experiments/pose-conditioned-depth/openmvs_moderate_baseline.py)

Used saved camera extrinsics and the same 448 × 252 RGB, pinhole grid, and estimator masks for every variant. Resized the saved OpenMVS masks with nearest neighbor before estimation, and used the same saved BRIA foreground masks at fusion. Asked for two source images and two geometric consistency iterations on CPU. Verified original camera calibration, DMap file hashes, source IDs, and recorded order before evaluation. All headers matched the requested pairs in order. A DMap header describes the views for the map, not whether both support a specific pixel. Seeded the common TSDF lattice from the first local run only, before reading results. Every trial in each sector has the same lattice seed hash, shape and active-cell count. [OpenMVS neighbor-file ranking](https://github.com/cdcseacave/openMVS/blob/8dad1e7/libs/MVS/Scene.cpp#L604-L619) · [DMap headers](https://github.com/cdcseacave/openMVS/blob/8dad1e7/libs/MVS/DepthMap.cpp#L265-L285)

Moderate replaced the second source on every reference. Its actual separation was **10.67–16.49°**, with median 15.04° and 15.09° in the two folds. The nearest source stayed unchanged (median 4.55° in both). The local plan had two references with both sources on the same side in each sector. The moderate plan had four and three, respectively, from the side preference and edge fallback. All runs were paired on the same 11 and 25 held-out probes, and all meshes hit every labeled spoke pixel. [Ordered source lists, per-ray depths and both repeats](../experiments/pose-conditioned-depth/openmvs-moderate-baseline-results.json)

| Sector and profile | Nearest projected raw point P90 | First-hit TSDF depth P90 | Hits in labeled openings |
| --- | ---: | ---: | ---: |
| 30–80°, local | 0.052–0.061 | 0.251–0.285 | 1,565–1,567 / 1,568 |
| 30–80°, moderate | 0.047–0.098 | 0.297–0.311 | 1,547–1,552 / 1,568 |
| 30–80°, moderate reversed | 0.099–0.120 | 0.275–0.344 | 1,528–1,557 / 1,568 |
| 300–350°, local | 0.079–0.081 | 0.288–0.296 | 2,320–2,335 / 2,339 |
| 300–350°, moderate | 0.081–0.649 | 0.313–0.333 | 2,304–2,306 / 2,339 |
| 300–350°, moderate reversed | 0.120–0.137 | 0.330–0.336 | 2,314–2,330 / 2,339 |

The ranges are the two observed runs. With the same order, the moderate plan had worse mesh P90 in both sectors on both estimates. Reversing the source order did not produce a repeatable gain. It is not valid to claim the difference across orders is all due to ranking because neither order repeated the depth maps byte-for-byte. Moderate gained some clear opening pixels but every variant still hit more than 97% of the labeled opening pixels. These are first hits on the untrimmed control meshes and can include rear surfaces. This tests capture-phase spacing at 448 × 252 and two stereo sources, not the complete app meshing profile or transfer to another recording.

In the first local control, the mesh first hit was farther from the reference in absolute depth than the nearest projected cloud point on **7/11** and **21/25** probes. A cloud point sampled within 1.5 px and the mesh hit on the exact annotation ray are not equivalent observations. The exact-ray follow-up in issue 01 found a nearer mesh intersection on probes with the larger error gap and a repeatable gain from stricter extraction on the same maps. [Exact witness rays and extraction ablation](01-rotation-flow-fusion.md#exact-witness-rays-on-the-full-masked-openmvs-folds)

```sh
# For each fold, choose its original annotation file and set start_degrees to 30 or 300.
suite=.scratch/turntable-dense-accuracy
runner="$suite/experiments/pose-conditioned-depth/openmvs_moderate_baseline.py"
export PYTHONPATH=python OPENBLAS_NUM_THREADS=1
python3 "$runner" prepare "$project_dir" "$run_dir/prepared" "$start_degrees" 50
for repeat in 1 2
do
  for profile in local moderate moderate-reverse
  do
    trial="$run_dir/$profile-$repeat"
    python3 "$runner" estimate "$run_dir/prepared" "$SPG_OPENMVS_BIN" "$trial" "$profile"
    python3 "$runner" score "$project_dir" "$run_dir/prepared" "$run_dir/local-1" "$trial" \
      "$fold_annotations" "$suite/ssr-5-spoke-tracks.json" > "$trial/score.json"
  done
done
python3 "$runner" summarize "$run_dir/prepared" "$run_dir"/*/score.json
```

### Front flange profile from the saved Dense reconstruction

Used the original `ssr-5` OpenMVS cloud of 316,509 vertices in its own world coordinates. The saved axis is +Z through the origin. Restricted the experiment to the front flange ribbon (`r = 0.835–0.900`, `z = 0.080–0.175` in scene units) and verified its location by projecting the points and fitted ribbon onto frames 25 and 48. The window was selected during exploratory inspection. We reserved object azimuths `[30°, 80°)` and `[270°, 320°)` from spline fitting. This split measures circumferential consistency in one Dense reconstruction.

The training estimate takes a median axial coordinate in each radius and 10° azimuth cell, then a median across azimuth cells for each radius. `geomdl` fits a cubic curve to the supported samples. A straight-line fit uses the same samples, radius range, and evaluation points. The score is the P90 of absolute axial offsets between Dense points and the profile.

| Reserved object azimuth | Dense points | Linear P90 | `geomdl` P90 |
| --- | ---: | ---: | ---: |
| 30–80° | 5,417 | 0.03039 | 0.02884 |
| 270–320° | 6,308 | 0.02573 | 0.02448 |

The fitted profile has nearby points within 0.01 scene units across all sampled profile positions in the reserved 10° sectors. The larger point-to-profile residuals show that the observed cloud still contains substantial scatter in the ribbon. The OBJ covers the fitted radial band only and provides a separate surface in the original coordinate frame. Use it as a geometric reference before replacing any portion of the pipeline mesh.

Reproduce with NumPy, SciPy, OpenCV, Matplotlib, and `geomdl==5.5.1` available to Python:

```sh
PYTHONPATH=python MPLBACKEND=Agg python3 \
  python/turntable_rim_profile.py \
  "$project_dir/temp/model_dense.ply" "$new_output_dir" \
  --radius 0.835 0.900 --axial 0.080 0.175 \
  --holdout 30 80 --holdout 270 320
PYTHONPATH=python python3 -m unittest discover \
  -s .scratch/turntable-dense-accuracy/experiments/rim-profile
```

[Experiment implementation](../../../python/turntable_rim_profile.py) · [Spline fitting API](https://nurbs-python.readthedocs.io/en/latest/module_fitting.html)

**Application integration.** **Dense → Wheel analysis → Analyze rim profile** chooses the front flange crop from a sector-wise estimate of the saved cloud's outer radius and axial reference. The fit requires broad angular support. It saves a deviation map, OBJ, and 3D preview for the current Dense cloud. [Application entry point](../../../python/turntable_wheel_analysis.py)

The macOS application's bundled runner built the map and the profile surface from the original `ssr-5` cloud. Automatic crop selection gave geomdl axial P90 values of 0.0284 and 0.0233 on the two reserved azimuth sectors, in scene units.
