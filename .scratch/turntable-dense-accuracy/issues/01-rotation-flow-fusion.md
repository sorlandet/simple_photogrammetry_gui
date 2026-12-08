# 01 — Rotation-flow consistency for turntable depth fusion

**Stage:** in-progress

**Status:** ready-for-agent

**Next:** Проверить строгую экстракцию ячеек на замороженном потоке приложения RGB → PCL → TSDF с теми же картами, позами и финальным trim. Сравнить её с текущим режимом на спицах и в проёмах, не меняя default по результатам одного видео.

**Type:** research

## Question

Can the measured turntable motion distinguish reliable depth on the wheel from reflections and nearby points fused from other views?

Hold the saved camera poses and input OpenMVS depth maps fixed in the first experiment. For stable OpenCV tracks, compare the measured motion with the projection of the same 3D depth hypothesis in other views. Test whether weighting depth samples by this residual improves the fused point cloud. Record occlusion and angular separation so several nearby views do not dominate the score.

## Evidence to collect

- [ ] Review the rotation-flow supervision in RotGS and the per-view angle refinement in OC-GS. Record which inputs are fixed, what the reported metrics measure, and which claims transfer to point-cloud accuracy. [RotGS, Eurographics 2026](https://doi.org/10.1111/cgf.70317) · [OC-GS, 2026 preprint](https://arxiv.org/abs/2609.31572)
- [ ] Record the OpenMVS version, enabled depth confidence checks, and how the point cloud records contributing views. Compare the proposed motion residual with the signals already used by fusion. [OpenMVS depth-map confidence](https://github.com/cdcseacave/openMVS/blob/develop/docs/wiki/Modules.md#depth-map-confidence)
- [x] Reproduce the baseline with saved turntable poses. Compare ordinary and motion-weighted fusion on held-out tracks using the same depth maps. Document errors on spokes, spoke coverage, and points projected into independently confirmed background.
- [ ] Keep source links, assumptions, negative results, and reproducible commands in this card.

## Shared benchmark

`ssr-5` is a single fixed-camera turntable video of a glossy wheel. The saved run has 72 views, 640 × 360 depth maps, and 316,509 fused points. Record median and P90 absolute depth error on tracked metal, coverage of those tracks, and false occupancy on RGB-confirmed background rays. Report the evaluated sample count and use the same lookup in both variants. Depths are in scene units. The track references were triangulated from the same video and poses, so they measure internal agreement. [Existing capture pipeline](../../fork-ideas/issues/16-turntable-background-masks.md)

## Comments

**2026-12-04.** On 83 tracked spoke samples, median and P90 absolute depth errors were 0.0104 and 0.0320 for the depth maps, and 0.0196 and 0.0662 for points from the full fused cloud. Cloud depth was sampled from the closest projected point within 1.5 depth-map pixels. Restricting the lookup to points that list the reference view left 67 matched samples. Their depth-map and cloud P90 values were 0.0266 and 0.0262. This motivates tracking point provenance and separating fusion error from ambiguous lookup near the surface.

**2026-12-04. Practitioner and maintainer findings.**

- An OpenMVS user reproduced erroneous visibility penalties near actual occluders. The maintainer’s September 2026 fix skips back-facing and extreme grazing views and checks the foreground occluder’s normal before applying a penalty. In the motion-residual test, count disagreements only where a track should remain visible. Report grazing and occluded samples separately and treat the upstream angle cutoff as specific to that visibility filter. [OpenMVS #1165](https://github.com/cdcseacave/openMVS/issues/1165)
- The OpenMVS maintainer changed the fusion reprojection tolerance after comparing frozen depth maps against laser scans on four Tanks and Temples scenes. The same experiments found that recycling pixels from rejected clusters gave denser clouds with lower precision on all four scenes. For `ssr-5`, use identical maps and report spoke depth error, matched track count, and false occupancy together. Record the active reprojection tolerance and keep pixel recycling off for the first comparison. [OpenMVS PR #1298](https://github.com/cdcseacave/openMVS/pull/1298)
- OpenMVS documents `--fusion-prior-weight=2` as a lower-support setting for a standalone cloud. Use it as a built-in control before coding the motion weight. The app supplies no explicit value. The installed binary contains the option and the local source at `8dad1e7` sets a default of `4`, while its usage guide lists `3`. Record the actual baseline binary and effective settings, and change one setting per comparison. [OpenMVS tuning guide](https://github.com/cdcseacave/openMVS/blob/develop/docs/wiki/Usage.md)
- The OC-GS authors recommend fixed camera exposure and diffuse lighting because reflections can violate the assumed object motion. On the saved wheel video, check track persistence across separated angles and score obvious highlight tracks separately from tracks anchored to metal features. [OC-GS capture notes](https://github.com/JaeLee18/OC-GS-Gaussian-Splatting-for-Irregular-Turntable-Capture#3-capturing-a-turntable-video)

**2026-12-04. Shared validation follow-up.**

- Reserve a contiguous angular sector before tuning Dense. Exclude its frames from depth estimation, source-view lists, fusion, and RGB background estimation. Use the same fitted camera poses and remaining input views for each variant. Annotate spokes and visible openings directly on the reserved RGB frames with the cloud hidden. Report spoke coverage and false occupancy on those frames alongside the existing depth-track scores. A July 2026 3DGS preprint shows why periodically skipping frames can make a view holdout easier than withholding a sector. This motivates a stronger view check. The resulting scores still depend on the camera poses and the single video. [Mind the Gap](https://arxiv.org/abs/2607.01556) · [Agisoft support on mesh-derived image annotations](https://www.agisoft.com/forum/index.php?topic=14780.0)
- If the same wheel is available, set scale from one physically measured and visible dimension. Use a straightedge across the rim lip and a depth gauge to measure the face at marked radii on spokes that can be identified in RGB. Reserve those readings for evaluation and report the signed depth errors in millimeters with repeat readings for measurement uncertainty. The nominal `17 × 8.0 · ET+24` specification leaves those local depths unspecified. This follows the industrial photogrammetry practice of reserving separate measured lengths for accuracy checks. [Mendikute et al., Fig. 12](https://www.mdpi.com/1424-8220/17/9/2066)
- NeRO’s Glossy-Real includes five photographed reflective objects with COLMAP poses and reference surfaces scanned after matting each object. Test whether the held-out image checks and the scan comparisons favor the same Dense variant on one object. ShinySMVS additionally provides exact poses and depth maps for rendered metal objects. These are external tests on different geometries and capture conditions. [NeRO, §4.1](https://arxiv.org/abs/2305.17398) · [ShinySMVS dataset](https://data.mendeley.com/datasets/fhzfnwsnzf/1)

**2026-12-04. First angular holdout on `ssr-5`.**

The sector was `[30°, 80°)`, containing frames 7–17. The OpenMVS scene, mask directory and stereo neighbor lists used the remaining 61 frames. Neighbor selection retained the original four-frame radius on each side of the turn. Cameras were fixed to the saved project poses and the sparse point cloud was empty. Frames 10, 12 and 14 were annotated from RGB with the clouds hidden. A labeled pixel counts as occupied when a projected point is within 1.5 pixels on the 640 × 360 grid. [Manual annotations](../ssr-5-sector-annotations.json)

Results from a fresh CPU run with OpenMVS 2.4.0 (`8dad1e7`). All 61 depth map headers named input views exclusively, including their stereo source IDs. SHA-256 checks matched for every map after each fusion.

| Fusion prior weight | Cloud points | Spoke pixels with support | Opening pixels occupied |
| --- | ---: | ---: | ---: |
| 4 | 206,229 | 3,581 / 3,644 (98.3%) | 1,108 / 1,568 (70.7%) |
| 2 | 97,528 | 3,348 / 3,644 (91.9%) | 879 / 1,568 (56.1%) |

Five uniform random samples of 97,528 points from the weight-4 cloud retained 93.0–94.9% spoke support and occupied 62.4–64.8% of the opening pixels. Weight 2 cleared more opening pixels than random sampling at equal point count and lost more spoke support. An exploratory comparison on maps that had gone through a second geometric refinement showed the same direction (opening occupancy 76.3% to 55.0% and spoke support 99.2% to 93.3%). These figures describe 2D projection coverage in manually labeled patches on one sector, conditional on the saved poses. The measured trade-off supports a comparison with local RGB free-space evidence while retaining weight 4 as the control.

Reproduce from the repository root with Python, NumPy, OpenCV and SciPy. Set `project_dir` to the existing `ssr-5` project, `openmvs_bin` to the directory of the installed OpenMVS tools and `run_dir` to a new absolute path. The run writes into that new directory.

```bash
repo_dir="$PWD"
python3 python/turntable_holdout.py prepare "$project_dir" "$run_dir" --start 30 --width 50
cd "$run_dir"
"$openmvs_bin/InterfaceCOLMAP" --working-folder "$run_dir/dense" \
    --input-file "$run_dir/dense" --output-file "$run_dir/model_colmap.mvs"
common_args=(--input-file model_colmap.mvs --working-folder "$run_dir" \
    --max-resolution 1024 --roi-border 10 --mask-path openmvs_masks \
    --ignore-mask-label 0 --view-neighbors-file turntable_neighbors.txt --gpu-device cpu)
"$openmvs_bin/DensifyPointCloud" "${common_args[@]}" --output-file maps.mvs --fusion-mode 1
shasum -a 256 depth*.dmap > frozen.sha256
for weight in 4 2; do
    "$openmvs_bin/DensifyPointCloud" "${common_args[@]}" --output-file "prior$weight.ply" \
        --geometric-iters 0 --postprocess-dmaps 0 --fusion-prior-weight "$weight"
    shasum -a 256 -c frozen.sha256
done
python3 "$repo_dir/python/turntable_holdout.py" score "$project_dir" "$run_dir" \
    "$repo_dir/.scratch/turntable-dense-accuracy/ssr-5-sector-annotations.json" \
    prior4.ply prior2.ply > scores.json
```

**2026-12-04. Follow-up.** Keep weight 4 as the control for motion weighting. With weight 4 fixed, RGB free-space rejection reduced opening occupancy on two held-out sectors while leaving spoke projection coverage within 0.2 percentage points. Use the same annotations and report the independent contribution of motion weights before combining them with RGB evidence. [RGB A/B results](02-rgb-free-space-depth.md#comments)

**2026-12-04. Stage diagnosis on tracked spokes.**

Reused 83 spoke probes on eight images from the earlier RGB track experiment. The probes were tracked through adjacent video frames with forward and backward OpenCV optical flow and triangulated with the saved poses. Compare depth in scene units with the reference from each probe. The nearest cloud sample minimizes 2D distance within 1.5 pixels. The frontmost cloud sample minimizes camera depth in that same neighborhood. The mesh depth is the first triangle hit, measured with a depth buffer. [Spoke probes](../ssr-5-spoke-tracks.json)

| Stage | Paired probes | Baseline median / P90 | RGB free space median / P90 |
| --- | ---: | ---: | ---: |
| Saved depth map | 83 | 0.0104 / 0.0320 | 0.0104 / 0.0320 |
| Cloud, nearest projection | 83 | 0.0196 / 0.0662 | 0.0196 / 0.0662 |
| Cloud, frontmost in the neighborhood | 83 | 0.0659 / 0.1089 | 0.0659 / 0.1119 |
| Trimmed Poisson mesh | 83 | 0.0487 / 0.0812 | 0.0487 / 0.0815 |

For the 67 probes with support from the reference view in both clouds, the RGB branch P90 was 0.0266 in the depth maps, 0.0262 for the nearest cloud sample supported by that view, and 0.0811 in the mesh. On all 83 RGB-branch probes, the frontmost cloud sample lay closer to the camera than the triangulated track and had no contribution from the reference view. Its closest contributing view was 129.5° away at the median. Rotation to the tracked endpoint gave P90 errors of 2.58 pixels for the raw depth, 2.57 for the view-supported cloud sample, and 10.90 for the frontmost cloud sample on the common 67 probes. These figures use the 640 × 360 grid and the full-turn reconstruction. The observations share the fitted poses and video.

Next compare motion-consistency weighting with the RGB-only branch using the same depth maps. Test whether corroborated motion helps distinguish the material surface from nearer projections contributed by other views. Gate the motion comparison on track visibility and record the angular distance to supporting views. Evaluate the two reserved sectors and report depth error together with spoke support and opening coverage. Use the depth-estimator comparison from card 03 if the raw maps still dominate error on regions with consistent motion. [RGB control](02-rgb-free-space-depth.md#comments) · [Pose-conditioned depth](03-pose-conditioned-depth-benchmark.md)

**2026-12-04. Rotation-flow confidence A/B on both held-out sectors.**

Re-fused the RGB-filtered maps. OpenCV DIS flow followed four consecutive input frames in each direction at 640 × 360. Both paths had to pass foreground, texture, photometric, forward-backward, epipolar, and projected-depth visibility checks. No held-out RGB or depth contributed to the confidence maps. The soft branch passed the smaller of the two residuals through a linear confidence multiplier between 1 at 1.5 px and 0.2 at 5 px. A second branch set confidence to zero when both reliable residuals reached 5 px. [Experiment script](../../../python/turntable_motion_fusion.py)

The installed OpenMVS build (`8dad1e7`) uses the confidence threshold for seed and join decisions. The dense point positions use the coordinate-wise median, and the stored weights do not shift that median. The soft branch changed 4,459 and 5,105 values, with zero and one crossing the raw confidence threshold of 0.1. The stronger branch zeroed 467 and 673 valid confidence values. Both paths passed the evidence checks at about 0.63% of valid depths in each fold. All map bytes outside the confidence channel matched the source, and the candidate maps kept their hashes through fusion.

| Held-out sector | Paired spoke probes | Trimmed mesh P90, RGB control → strong motion gate | Opening pixels covered by the trimmed mesh | Spoke pixels covered |
| --- | ---: | ---: | ---: | ---: |
| 30–80° | 11 | 0.0715349 → 0.0715354 | 1,568 / 1,568 → 1,568 / 1,568 | 3,644 / 3,644 in both |
| 300–350° | 25 | 0.0574918 → 0.0574916 | 2,309 / 2,339 → 2,309 / 2,339 | 4,535 / 4,535 in both |

The soft branch also left these metrics unchanged. On all 36 probes, the measured nearest and frontmost point depths were the same as the RGB control in both motion branches. An audit looked up the stored contributing views of each RGB-control frontmost point. The strong gate zeroed no confidence within one pixel of its projected location in any contributing view. Confidence changed near three of the 36 frontmost points without falling to zero. The result supports retaining the RGB-only control. Future motion tests need to cover the contributing pixels of known foreground overlaps before another full fusion run. [Spoke probes](../ssr-5-spoke-tracks.json) · [Held-out meshing observation](02-rgb-free-space-depth.md#comments)

Reproduce by preparing the two RGB control workspaces in card 02, then writing a new motion workspace from each. Re-fuse and mesh with the RGB control settings and use the same held-out annotations. Omit `--reject-strong` for the soft branch.

```bash
OPENBLAS_NUM_THREADS=1 python3 python/turntable_motion_fusion.py "$rgb_dir" "$motion_dir" --reject-strong
```

**2026-12-05. Pixel provenance audit.** The audit of the earlier 36 frontmost probes covers 143 point-to-view references. Four references near the projected points changed confidence, and none reached zero. The OpenMVS PLY stores contributing image IDs. Its saved point is a coordinate-wise median, so the image projection can land away from the exact source pixel used during fusion. This limits the conclusion to the tested projection neighborhoods. For the next replay, capture accepted cluster members `(view ID, x, y)`, keyed by output point, in `SceneDensify.cpp`. Keep recycling at the baseline setting and confirm that the instrumented run emits the same cloud from the frozen RGB-filtered maps before examining the motion gates on those pixels. [OpenMVS fusion source](https://github.com/cdcseacave/openMVS/blob/8dad1e7/libs/MVS/SceneDensify.cpp#L2676-L2739)

### Exact fusion-pixel replay on ssr-5

**2026-12-05.** Recompiled only `SceneDensify.cpp` and relinked `libMVS.dylib` in a temporary folder, using the original OpenMVS 2.4.0 (`8dad1e7`) Ninja build inputs. The trace writes each retained point's input pixels in cluster order with both the local image index and the source frame ID. The two traced PLYs reproduced all **175,161** and **179,004** RGB-control vertices byte for byte. All 61 and 63 input map hashes stayed unchanged. Recomputing the coordinate-wise median from the traced depth pixels reproduced every selected point within `2e-5` scene units. [Trace build](../experiments/fusion-pixel-audit/build_trace.py) · [Replay checks](../experiments/fusion-pixel-audit/fuse_trace.py)

Within 1.5 px of each held-out spoke probe on the OpenCV 640 × 360 grid, selected the frontmost point if its camera-Z was more than 2% below the triangulated reference. The paired control was the nearest point in image space with depth within 1% of the same reference. These rules picked 7 of 11 probes and 8 of 25 probes, yielding 15 distinct pairs. The holdout images and track labels only selected the audit points. All motions, confidences, and contributing pixels came from the training folds. [Point and pixel audit](../experiments/fusion-pixel-audit/audit_pixels.py)

| Sector | Point group | Points | Exact contributing pixels | Four-frame paths in both directions | Valid residuals in both directions | Pixels reweighted | Pixels crossing fusion threshold |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 30–80° | Too near | 7 | 26 | 26 | 3 | 3 | 0 |
| 30–80° | Agreeing control | 7 | 25 | 20 | 1 | 0 | 0 |
| 300–350° | Too near | 8 | 39 | 39 | 0 | 0 | 0 |
| 300–350° | Agreeing control | 8 | 31 | 18 | 0 | 0 | 0 |

The three reweighted inputs belonged to two points. Confidence remained at 0.341, 0.349, and 0.753 after weighting, above the 0.1 fusion threshold. None exceeded the 5 px contradiction threshold in both directions. For the too-near group in 30–80°, the first checks to fail most often were forward–backward consistency (27 of 52 pixel-directions) and photometric consistency (8 of 52). In 300–350°, the first failures were mostly photometric consistency (59 of 78 directions) and epipolar agreement (11 of 78). All 65 pixels in these two groups had the required contiguous input paths. Only one of the 15 near/control pairs shared a contributing view. The median angular separation between the contributing and held-out views of the near groups was 145° and 125°. This describes reach and rejection on the selected examples. A comparison of track quality across these groups also depends on their viewing angles.

The first blocker for this motion gate is reliable flow on the actual contributing pixels. The current confidence curve reached only two of the 15 audited near points and left their cluster membership eligible for fusion. Test improved correspondence on these fixed pixel pairs before running another confidence or meshing sweep.

Replay on macOS with the existing OpenMVS Ninja build and the original executable. For each sector, set `rgb_dir` to its frozen RGB-filtered workspace from card 02 and `gate_dir` to the archived strong-motion output. Use fresh `trace_lib` and `trace_run` paths.

```sh
scripts=.scratch/turntable-dense-accuracy/experiments/fusion-pixel-audit
python3 -m unittest discover -s "$scripts"
python3 "$scripts/build_trace.py" "$openmvs_build" "$trace_lib"
python3 "$scripts/fuse_trace.py" "$rgb_dir" "$trace_run" \
  "$SPG_OPENMVS_BIN/DensifyPointCloud" "$trace_lib"
OPENBLAS_NUM_THREADS=1 python3 "$scripts/audit_pixels.py" "$project_dir" \
  "$trace_run" "$gate_dir" "$trace_run/audit.json"
```

### Depth errors in the saved application reconstruction

Re-ran the 83 tracked RGB spoke probes on the original `ssr-5` project's saved 640 × 360 depth maps, 316,509 OpenMVS points, and actual decimated pipeline mesh. Absolute depth P90 was 0.0320 on the raw depth maps, 0.0662 on the closest projected point within 1.5 px, 0.1089 on the frontmost point in that neighborhood, and 0.0812 on the mesh, all in scene units. The frontmost cloud point was closer than the triangulated reference in all 83 comparisons. The references come from the same recording and saved poses. These scores support a stage diagnosis on the observed spokes. Moving reflections are a plausible source of bad matches, and this check does not measure their effect independently. [Saved mesh comparison](02-rgb-free-space-depth.md#opening-coverage-in-the-saved-application-projects)

### Exact witness rays on the full masked OpenMVS folds

Reused the **local** controls from the [moderate-stereo experiment](03-pose-conditioned-depth-benchmark.md#moderate-stereo-baseline-on-the-complete-masked-training-arcs). The two training sets contain 61 and 63 frames from `ssr-5`. No frame providing a reference track entered the matching or the TSDF. Rechecked the camera calibration, training input and DMap hashes, two recorded source views, and frozen lattice. Reproduced the archived nearest projected sample, minimum camera-Z sample and rasterized first mesh depth on each of the 11 and 25 held-out spoke probes.

Cast the annotation ray, the exact ray through the nearest projected point, and the exact ray through the minimum-Z point selected within 1.5 px. Preserve the source DMap frame and pixel for each selected 3D point. For a point that lies behind the first mesh hit, query the exact ray again in its own ±0.02 scene-unit band to distinguish a retained but obscured surface from no triangle hit in that band. Replayed the unchanged field accumulator on the eight corners of cells the ray crosses in that band. A mixed-sign cell does not itself establish a ray intersection. Reference depths were used only for the annotation ray and for identifying the original approximate nearest-point score gap. There is no independent reference depth at the off-center sample location. [Trace runner](../experiments/pose-conditioned-depth/openmvs_witness_trace.py)

On the first local estimates, shifting to the exact **nearest projected point** ray changed the first mesh Z by at most **0.00069** scene units across all 36 probes. The per-fold median subpixel offsets were 0.056 and 0.083 px. There were **23** probes where the first mesh hit had more than 0.02 additional absolute error versus the nearest raw sample in the original benchmark. All 23 still hit a surface closer than the raw point on its exact ray. A second intersection near the raw depth survives on **9** of them. The other **14** have no triangle hit in the witness band. On **8** of those 14, every crossed cell in the band is observed without a sign change. The other six cross at least one mixed-sign cell but still lack a mesh hit on the ray in that band. This does not show that the raw witness is the physical spoke. It does show that the large gap is not explained by the subpixel shift for these nearest samples.

Minimum-Z points are different witnesses. Their median offsets were 1.23 and 1.03 px. Switching to their exact rays changed the first mesh hit by more than 0.02 on six probes and exposed a near-depth triangle absent on the annotation ray on five. The 1.5 px neighborhood is consequential for frontmost scoring even when it does not explain the nearest-point gap.

The second local estimates showed the same qualitative split. Of the 29 extra-error probes, all still have a first hit closer than the raw witness on its exact ray, with 11 retained witness surfaces and 18 missing surfaces in the band. One of the 29 had a first-hit change larger than 0.02 from switching rays, so the effect is not uniformly zero. The two estimates are repeat runs from one video and their probe counts are not independent samples.

#### Strict extraction on the same averaged field

Replayed the same lattice, depth maps, sector averages, TSDF and band, changing only the extraction mask. The strict policy requires a nonadjacent pair of 30° sectors at **each of the eight corners** before extracting a cell. The permissive control requires an observation at all eight, regardless of sector count. Checked identical integration grid and observed-support counts, and verified that the stricter mesh never introduces an earlier hit on any audited ray. This test does not alter depth estimation, the raw cloud, PCL or final RGB trim. [Per-ray audit and control metrics](../experiments/pose-conditioned-depth/openmvs-witness-trace-results.json)

| Sector and local estimate | P90 depth error, observed → strict | Mesh hits in labeled openings | Mesh hits on labeled spokes |
| --- | ---: | ---: | ---: |
| 30–80°, first | 0.25098 → 0.20949 | 1,565 → 1,310 / 1,568 | 3,644 → 3,643 / 3,644 |
| 30–80°, repeat | 0.28454 → 0.16892 | 1,567 → 1,315 / 1,568 | 3,644 → 3,644 / 3,644 |
| 300–350°, first | 0.29588 → 0.11025 | 2,335 → 1,557 / 2,339 | 4,535 → 4,530 / 4,535 |
| 300–350°, repeat | 0.28837 → 0.05883 | 2,320 → 1,596 / 2,339 | 4,535 → 4,535 / 4,535 |

All of the 11 and 25 probe rays retained a first mesh hit in both variants on both estimates. Strict extraction moved the first hit later on **5/11, 11/11, 16/25 and 19/25** annotation rays in table order. On the corresponding exact nearest-witness rays, it exposed an already present but obscured surface on **1, 2, 5 and 7** rays. It does not synthesize missing surfaces. The smaller opening hit counts are encouraging, but the remaining hits can include wheel surfaces farther behind a window. Keep the change experimental until it is tested against the application's `RGB → PCL → TSDF` and final trim on the same inputs. Do not compare first-hit gains alone without checking missing spokes.

```sh
# Reuse a prepared masked fold and both local trial workspaces from issue 03.
suite=.scratch/turntable-dense-accuracy
runner="$suite/experiments/pose-conditioned-depth/openmvs_witness_trace.py"
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$runner" "$project_dir" \
  "$run_dir/prepared" "$run_dir/local-1" "$fold_annotations" "$suite/ssr-5-spoke-tracks.json" \
  --strict-mesh "$output_dir/strict-local-1.ply"
# For the repeat, use local-2 and a fresh output PLY, and add --anchor "$run_dir/local-1".
```
