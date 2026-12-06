# 02 — RGB-confirmed free space for depth estimation and fusion

**Stage:** review

**Status:** ready-for-agent

**Next:** Не использовать RGB NCC для trim по результатам SSR. Оставить Baseline и Spoke protection для сравнения и проверить фиксированные профили на отдельной записи другого диска. Пока её нет, перейти к 03 и сравнить источники глубины на тех же позах с одним fusion, не подбирая новый порог на этих восьми лучах.

**Type:** research

## Question

Can RGB-confirmed background seen through the wheel rule out incorrect depth hypotheses in the openings between spokes?

Project reliable background rays into the wheel volume using the saved turntable poses. Keep evidence from the RGB sequence, the BRIA/rembg mask, the prepared OpenMVS mask, and the depth map separately traceable. Treat the two masks as related inputs. Where a ray has no usable depth or reliable RGB evidence, leave its occupancy unknown.

## Evidence to collect

- [ ] Review how VHS uses a multi-view visual hull to set depth bounds. Record how to adapt those bounds to the turntable video and how mask errors and occlusions affect the bounds. [VHS, WACV 2025](https://kandel.informatik.uni-bonn.de/publications/plack-2025-vhs)
- [ ] Review cases where consistent segmentation errors survive multi-view filtering. Collect candidate checks for stable background texture, sufficient angular separation, and registration and mask-edge uncertainty. [MaRO-GS, 2026 preprint, Appendix F](https://arxiv.org/html/2610.06472v1#A6)
- [ ] First test the free-space evidence on saved depth samples before fusion. Evaluate depth-search bounds separately so a change in estimation can be distinguished from a change in fusion. Reuse the [shared benchmark](01-rotation-flow-fusion.md#shared-benchmark), with evaluation frames excluded from building and tuning the RGB evidence.
- [ ] Keep source links, test data provenance, configuration, and positive and negative findings in this card.

## Comments

**2026-12-04.** The strict background sample contains 268 RGB-confirmed pixels in frames 12 and 67. It is concentrated in two small areas. On the inspected bridge-point observation in frame 60, BRIA marks background while the prepared OpenMVS mask marks foreground. Record projected pixel coordinates and the mask preparation step when investigating this disagreement.

**2026-12-04. Practitioner and maintainer findings.**

- An Agisoft forum participant reports that subtraction against an empty image works well for a static wall, gets confused by the rotating platform, and can erase object regions that resemble the background. On `ssr-5`, require a repeatable patch of registered static background and exclude wheel highlights and uncertain boundary pixels from the free-space votes. For a repeat capture, include an empty reference at the same camera settings as a direct control. [Agisoft turntable thread](https://www.agisoft.com/forum/index.php?topic=16141.0) · [Agisoft capture guide](https://agisoft.freshdesk.com/support/solutions/articles/31000163268-turntable-capturing-scenario-and-processing-workflow)
- A COLMAP user reproduced different mask lookup behavior across stages. `view.png` blocked all extracted features for `view.jpg` and left all stereo-fusion points, while `view.jpg.png` blocked both on the same test. This motivates checking the raster consumed by each stage. Start with frame 60 and trace the same projected ray through BRIA, the prepared OpenMVS mask, the effective ignore label, and the depth pixel. Record the file name and pixel coordinates at each resolution so we can locate where the labels diverge in our pipeline. [COLMAP #5185](https://github.com/colmap/colmap/issues/5185)
- A SAM 2 user reported false holes in foreground masks and pointed out that a size-based hole fill can erase a real opening. For the wheel, keep annotated examples of both a narrow spoke opening and a false hole on shiny metal. Check that mask processing preserves the opening and that a segmentation hole by itself contributes no free-space vote. Extend the held-out RGB checks across several gaps and angles before measuring the effect on spoke coverage. [SAM 2 #316](https://github.com/facebookresearch/sam2/issues/316)

**2026-12-04. RGB free-space holdout A/B.**

Two CPU runs used OpenMVS 2.4.0 (`8dad1e7`), saved camera poses, the same input maps per fold, and `--fusion-prior-weight 4` for both variants. The experiment read RGB and BRIA mask seeds only for input views. At 640 × 360, a 5 × 5 patch with local grayscale standard deviation of at least 6 and average luminance-weighted RGB difference of at most 8 had to match textured background within two BRIA seed views. The seed views had to be at least 20° from the checked frame and in nonadjacent 30° sectors. A depth sample was cleared only when its world position projected into RGB-confirmed background in two angularly separated input views. The original OpenMVS masks and all other map channels were reused. [Experiment script](../../../python/turntable_free_space.py)

| Sector | Labeled frames | Opening pixels occupied | Spoke pixels with support | Cloud points |
| --- | --- | ---: | ---: | ---: |
| 30–80° | 10, 12, 14 | 1,108 / 1,568 → 831 / 1,568 (70.7% → 53.0%) | 3,581 / 3,644 → 3,584 / 3,644 (98.3% → 98.4%) | 206,229 → 175,161 |
| 300–350° | 63, 65, 67 | 1,508 / 2,339 → 557 / 2,339 (64.5% → 23.8%) | 4,442 / 4,535 → 4,435 / 4,535 (97.9% → 97.8%) | 210,611 → 179,004 |

The first fold removed 575,148 of 4,806,744 valid depth samples. The second removed 615,574 of 4,927,710 with the same thresholds. In five samples of the baseline cloud at the same point count as the corresponding RGB cloud, opening occupancy was 1,073–1,096 and 1,422–1,471 pixels. The first fold found 174,824 RGB-confirmed background pixels in prepared OpenMVS foreground, including 183 in frame 60. The BRIA seed uses exact black pixels before downsampling and erosion. This audit does not revisit the earlier single-pixel threshold disagreement. These are projection scores in annotated patches from a single video with fixed saved poses. [First sector labels](../ssr-5-sector-annotations.json) · [Second sector labels](../ssr-5-sector-300-annotations.json)

Reproduce from the repository root. Use the [holdout setup](01-rotation-flow-fusion.md#comments) to generate `source_dir` with `[30°, 80°)` or `[300°, 350°)` excluded and a baseline `prior4.ply`. Set `rgb_dir` to a new absolute path, `annotations` to the matching file above, and use the same `project_dir` and `openmvs_bin`.

```bash
repo_dir="$PWD"
OPENBLAS_NUM_THREADS=1 python3 python/turntable_free_space.py "$project_dir" "$source_dir" "$rgb_dir"
cd "$rgb_dir"
shasum -a 256 depth*.dmap > frozen.sha256
"$openmvs_bin/DensifyPointCloud" --input-file model_colmap.mvs --working-folder "$rgb_dir" \
    --output-file prior4-rgb.ply --max-resolution 1024 --roi-border 10 \
    --mask-path openmvs_masks --ignore-mask-label 0 --view-neighbors-file turntable_neighbors.txt \
    --gpu-device cpu --geometric-iters 0 --postprocess-dmaps 0 --fusion-prior-weight 4
shasum -a 256 -c frozen.sha256
python3 "$repo_dir/python/turntable_holdout.py" score "$project_dir" "$rgb_dir" \
    "$annotations" "$source_dir/prior4.ply" prior4-rgb.ply > scores.json
```

**2026-12-04. Full-turn fusion and meshing on `ssr-5`.**

Copied all 72 saved 640 × 360 OpenMVS maps into a separate run directory. The full-turn split contained every registered frame and had an empty `held_out` list. Re-fusing the untouched copies gave a cloud byte-for-byte identical to the saved project cloud. The RGB filter cleared 925,259 of 5,754,805 valid depth samples with the holdout thresholds. The original maps stayed byte-for-byte intact. Only the depth values at rejected pixels changed in the candidate maps.

Both clouds used `--fusion-prior-weight 4` and the same saved maps, poses, neighbors, and masks. Poisson was run on each cloud with `--depth 10 --density --pointWeight 10 --samplesPerNode 2 --confidence`, followed by `SurfaceTrimmer --trim 4 --removeIslands`. For the density control, uniformly sampled 259,551 complete baseline PLY vertices with NumPy `default_rng(0)` and kept the same meshing settings.

| Stage | Baseline | RGB free space | Density control |
| --- | ---: | ---: | ---: |
| Fused points | 316,509 | 259,551 | 259,551 |
| Opening pixels covered by points (within 1.5 px) | 3,386 / 3,907 (86.7%) | 1,010 / 3,907 (25.9%) | 3,310 / 3,907 (84.7%) |
| Opening pixels covered by raw Poisson triangles | 3,907 / 3,907 (100%) | 1,725 / 3,907 (44.2%) | |
| Opening pixels covered by trimmed mesh triangles | 3,907 / 3,907 (100%) | 1,616 / 3,907 (41.4%) | 3,907 / 3,907 (100%) |
| Spoke pixels covered by trimmed mesh triangles | 8,179 / 8,179 | 8,179 / 8,179 | 8,179 / 8,179 |
| Trimmed mesh triangles | 2,257,766 | 1,876,079 | 1,863,343 |

Triangle coverage was measured at pixel centers with a depth buffer and the saved poses. On 981 common triangulated tracks, the cleaned-mesh median absolute depth residual went from 0.0913 to 0.0846 scene units and P90 went from 0.3231 to 0.3202. The filter improved the openings while much of the noise on the metal remained visible. These are in-sample projection and depth checks. All six annotated views contributed to the full-turn reconstruction. [First sector labels](../ssr-5-sector-annotations.json) · [Second sector labels](../ssr-5-sector-300-annotations.json)

**2026-12-04. Meshing the RGB-only holdout controls.** Used the same Poisson and `SurfaceTrimmer` settings on the existing 61- and 63-view RGB-filtered clouds. Projected points covered 53.0% and 23.8% of the annotated opening pixels in the two excluded sectors. The cleaned meshes covered 100% and 98.7% of those pixels. Spoke coverage was 100% in both meshes. The full-turn opening improvement therefore needs a separate holdout mesh check before adoption. Test a mesh correction against trusted input RGB rays while preserving the spoke coverage benchmark. [Rotation-flow A/B and paired depth measurements](01-rotation-flow-fusion.md#comments)

**2026-12-04. Mesh trim using RGB rays and Dense support.** Reused the three RGB-filtered point clouds and cleaned Poisson meshes. For the RGB trim, a triangle's corners, edge midpoints, and centroid had to project within eroded, RGB-confirmed background in two nonadjacent 30° sectors. Both holdouts only used training RGB and masks for this step. For the Dense-support trim, use SciPy `cKDTree` to find the nearest cloud point for each mesh vertex. The support radius is 1.5 times the distance from that cloud point to its sixth other nearest point. Remove a triangle if all three corners fall outside their local support radii. The combined pass removes the union of RGB-contradicted and unsupported triangles. All retained vertices stay in place. [Mesh trim script](../../../python/turntable_mesh_free_space.py)

| Evaluation | Opening pixels | RGB cloud + Poisson | RGB rays trim | Dense support trim | Combined trim |
| --- | ---: | ---: | ---: | ---: | ---: |
| Held out 30–80° | 1,568 | 1,568 (100%) | 1,568 (100%) | 1,265 (80.7%) | 1,229 (78.4%) |
| Held out 300–350° | 2,339 | 2,309 (98.7%) | 2,309 (98.7%) | 2,073 (88.6%) | 2,071 (88.5%) |
| Full turn | 3,907 | 1,616 (41.4%) | 1,609 (41.2%) | 1,329 (34.0%) | 1,322 (33.8%) |

All counts in the table are covered opening pixels. The combined pass removed 40,904, 39,364, and 32,178 triangles respectively. Every labeled spoke pixel stayed covered in all three experiments. The same 11 and 25 held-out spoke probes were matched, with mesh P90 depth residuals unchanged at 0.0715 and 0.0575 scene units. The full-turn result is in-sample. All three runs used the same trim thresholds. Dense support accounted for most of the recovered openings, and substantial occlusion remains in the two reserved sectors.

Reproduce from the repository root using the RGB-fusion workspace as `rgb_dir`, its trimmed Poisson mesh as `cleaned_ply`, and a new output path. Omit `--dense-cloud` for the RGB-only trim. For the support-only control, call `trim_ply` with an empty list of views and the same decoded Dense cloud.

```bash
OPENBLAS_NUM_THREADS=1 python3 python/turntable_mesh_free_space.py \
    "$project_dir" "$rgb_dir" "$cleaned_ply" "$output_ply" \
    --dense-cloud "$rgb_dir/prior4-rgb.ply"
```

**2026-12-04. Free space in front of observed depth.** Started from the combined RGB and Dense-support meshes. At 640 × 360, a saved input depth patch can bound clear space when all nine samples in its 3 × 3 neighborhood are valid, have confidence at least 0.65, and span at most 1% of the closest sample's depth. The closest sample must be more than 2% deeper than the triangle's corners, edge midpoints, and centroid in each of two nonadjacent 30° sectors. The 2% margin uses the installed OpenMVS build's 1% depth-agreement threshold and 2× visibility margin as a starting point. Held-out views contributed no depth to the pass. [Mesh trim script](../../../python/turntable_mesh_free_space.py)

| Evaluation | Triangles removed | Opening pixels covered | Spoke pixels covered | Paired spoke depth P90 |
| --- | ---: | ---: | ---: | ---: |
| Held out 30–80° | 257,180 | 1,229 → 1,217 / 1,568 (78.4% → 77.6%) | 3,644 → 3,635 / 3,644 | 0.0715 → 0.0420 on 11 probes |
| Held out 300–350° | 289,642 | 2,071 → 1,849 / 2,339 (88.5% → 79.1%) | 4,535 → 4,502 / 4,535 | 0.0575 → 0.0575 on 25 probes |
| Full turn | 376 | 1,322 → 1,322 / 3,907 | 8,179 → 8,179 / 8,179 | 0.0771 → 0.0771 on 83 probes |

All previously matched probes remained measurable. The held-out effect is mixed across sectors, with visible spoke loss on the second. The full-turn maps store recalibrated OpenMVS confidence, whereas the two CPU holds store raw matching confidence. The same 0.65 cutoff left 28,722 reliable depth patches on the full turn and 1,826,328 and 1,852,575 on the held-out folds. The full-turn result therefore cannot establish that denser angular sampling made the trim unnecessary. Retain the RGB plus Dense-support mesh as the control while validating any confidence calibration change on independent data.

Run the depth-only pass on the combined trimmed mesh from the preceding experiment. Use its original RGB-fusion workspace for the depth maps.

```bash
OPENBLAS_NUM_THREADS=1 python3 python/turntable_mesh_free_space.py \
    "$project_dir" "$rgb_dir" "$combined_ply" "$output_ply" --depth-space-only
```

**2026-12-04. OpenMVS confidence recalibration on frozen depth.** Copied the 61 and 63 RGB-filtered training maps from the two holdouts and ran the OpenMVS 2.4.0 (`8dad1e7`) confidence postprocess. The saved confidence flag changed in all 124 maps. Decoded depth samples, camera projections, and frame angles were identical within each pair. The same RGB plus Dense-support mesh, 3 × 3 patch rule, depth margin, and sector votes were used in every comparison.

At the common threshold of 0.65, the original maps admitted 1,826,328 and 1,852,575 coherent patches. After recalibration they admitted 14,022 and 11,436. The recalibrated pass removed only 119 and 177 triangles, with the same measured coverage and depth residuals as the starting meshes. For a matched-count comparison, apply the 0.65 floor to raw confidence and the installed OpenMVS 0.07 admission floor to recalibrated confidence. Rank each view's eligible patches by minimum confidence in the patch and use the smaller eligible count for both maps. This gave 1,209,011 patches per variant in the first fold and 1,237,374 in the second, with counts matched for every view.

| Held-out sector | Variant | Triangles removed | Opening pixels covered | Spoke pixels covered | Paired spoke depth P90 |
| --- | --- | ---: | ---: | ---: | ---: |
| 30–80° | RGB + Dense support | — | 1,229 / 1,568 | 3,644 / 3,644 | 0.0715 |
| 30–80° | Raw confidence, matched count | 179,777 | 1,219 / 1,568 | 3,642 / 3,644 | 0.0581 |
| 30–80° | Recalibrated confidence, matched count | 198,754 | 1,217 / 1,568 | 3,644 / 3,644 | 0.0581 |
| 300–350° | RGB + Dense support | — | 2,071 / 2,339 | 4,535 / 4,535 | 0.0575 |
| 300–350° | Raw confidence, matched count | 203,978 | 1,851 / 2,339 | 4,519 / 4,535 | 0.0575 |
| 300–350° | Recalibrated confidence, matched count | 214,763 | 1,852 / 2,339 | 4,525 / 4,535 | 0.0575 |

P90 uses the same 11 and 25 paired triangulated spoke probes and is expressed in scene units. Recalibration preserved two and six additional spoke pixels at the matched patch count. Opening coverage moved by two and one pixels and P90 was identical with both confidence sources. The second fold still lost ten spoke pixels relative to the starting mesh. Keep RGB plus Dense support as the control. Trace the losses to the training rays that voted against those triangles before adjusting the filter. These results cover one capture and two excluded sectors. [Annotations](../ssr-5-sector-annotations.json) · [Second sector annotations](../ssr-5-sector-300-annotations.json) · [Spoke probes](../ssr-5-spoke-tracks.json)

For each fold, copy the saved RGB-filtered `.dmap` files, `split.json`, `model_colmap.mvs`, and `turntable_neighbors.txt` from the preceding run to a fresh absolute `calibrated_dir`. Link that run's `dense` and `openmvs_masks` into the copy. Run the confidence postprocess and the two matched-count variants from the repository root, with distinct output paths.

```bash
"$openmvs_bin/DensifyPointCloud" --input-file model_colmap.mvs --working-folder "$calibrated_dir" \
    --output-file recalibrated.mvs --max-resolution 1024 --roi-border 10 \
    --mask-path openmvs_masks --ignore-mask-label 0 --view-neighbors-file turntable_neighbors.txt \
    --gpu-device cpu --fusion-mode 1 --geometric-iters 0 --postprocess-dmaps 8
OPENBLAS_NUM_THREADS=1 python3 python/turntable_mesh_free_space.py \
    "$project_dir" "$calibrated_dir" "$combined_ply" "$calibrated_ply" \
    --depth-space-only --match-raw-confidence "$rgb_dir"
OPENBLAS_NUM_THREADS=1 python3 python/turntable_mesh_free_space.py \
    "$project_dir" "$calibrated_dir" "$combined_ply" "$raw_ply" \
    --depth-space-only --match-raw-confidence "$rgb_dir" --raw-at-matched-budget
```

Omit `--match-raw-confidence` for the recalibrated pass at 0.65. Score the frontmost mesh surface in the held-out views by rasterizing triangles at 640 × 360 with the saved COLMAP poses. Count covered pixels in the opening and spoke polygons. For depth P90, sample that surface at the source locations of probe tracks with both views inside the excluded sector, and compare to the triangulated reference depths on the probes measurable in both meshes.

**2026-12-04. PCL candidates.**

- `OrganizedEdgeBase` labels the near and far sides of discontinuities in camera-space depth. It handles missing depth separately. `OrganizedEdgeFromNormals` adds high-curvature evidence. Use these labels on individual OpenMVS maps with their original pixel grids and poses. A fused PLY has already lost the image grid. OpenMVS zeros and non-finite depths denote unknown space in this experiment. [PCL organized edge API](https://pointclouds.org/documentation/classpcl_1_1_organized_edge_base.html) · [Implementation](https://pointclouds.org/documentation/organized__edge__detection_8hpp_source.html)
- `OrganizedFastMesh` connects neighbors in a single depth image and can omit shadowed faces and limit edge length. A useful meshing control would reconstruct local triangles from the saved training maps, transform them into the wheel frame with the saved poses, and retain only triangles supported by another angular sector. Score it against Poisson on both openings and spoke coverage. The PCL method covers per-view meshing. The cross-view consensus would belong to this experiment. [PCL OrganizedFastMesh](https://pointclouds.org/documentation/classpcl_1_1_organized_fast_mesh.html)
- `SupervoxelClustering` returns connected 3D regions and an adjacency graph that can summarize point geometry and normals. Wheel-specific per-node data could include distance to the rim and bolt circle, voting views, and the original mask observations. Keep vote provenance attached to the underlying points. A coarse voxel size can group geometry across a narrow gap. [PCL supervoxel guide](https://pointclouds.org/documentation/tutorials/supervoxel_clustering.html)
- `SampleConsensusModelCircle3D` and cylinder segmentation can fit a physical reference on selected rim points to check center, axis, and radial deviation. Compare the fitted radius to the dimension of the corresponding physical surface. The nominal wheel diameter alone does not give the outside lip diameter. [PCL 3D circle](https://pointclouds.org/documentation/classpcl_1_1_sample_consensus_model_circle3_d.html) · [PCL cylinder segmentation](https://pointclouds.org/documentation/tutorials/cylinder_segmentation.html)

**2026-12-04. Audit of removed spoke pixels and a signed depth-edge guard.** Mapped the ten disappeared spoke pixels from frames 63, 65 and 67 to the frontmost triangle IDs in the RGB plus Dense-support control at the same 640 × 360 sample centers. They correspond to ten distinct triangles. For those IDs, replayed each training view's seven-point vote using the same matched-count recalibrated confidence maps. The ten faces received 52 votes across 14 training frames. For seven affected pixels, frames 47, 48, 56 and 57 supplied 29 votes with sampled depths about 3–4% behind the mesh. The projected centroid for the inspected example fell inside the visible spoke in all three RGB crops. Three other affected pixels received training votes near a depth edge. Across all actual votes, 45 of 52 vote centroids were more than two pixels from the far side of a depth discontinuity. The two patterns point to both edge-adjacent errors and repeated deeper depth estimates on the spoke.

Tested a simplified PCL-inspired signed edge mask in OpenCV. In each training map, mark a valid pixel on the far side when the nearest valid depth in its 3 × 3 neighborhood is less than center depth divided by 1.02. Ignore missing values in the neighborhood minimum. Use `cv2.distanceTransform` with `DIST_C` for distance to that mask. Set the trusted depth limit to zero within the specified number of pixels of the mask, then replay the original triangle and sector rules. The edge definition and guard use only training depth.

| Held-out sector | Excluded distance | Triangles removed | Opening pixels covered | Spoke pixels covered | Paired spoke depth P90 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 30–80° | No edge guard | 198,754 | 1,217 / 1,568 | 3,644 / 3,644 | 0.0581 |
| 30–80° | 1 pixel | 180,856 | 1,217 / 1,568 | 3,644 / 3,644 | 0.0581 |
| 30–80° | 2 pixels | 157,386 | 1,218 / 1,568 | 3,644 / 3,644 | 0.0581 |
| 300–350° | No edge guard | 214,763 | 1,852 / 2,339 | 4,525 / 4,535 | 0.0575 |
| 300–350° | 1 pixel | 193,766 | 1,852 / 2,339 | 4,527 / 4,535 | 0.0575 |
| 300–350° | 2 pixels | 165,001 | 1,860 / 2,339 | 4,528 / 4,535 | 0.0575 |

At a distance of zero, removal matched the original experiment. The existing 3 × 3 coherence test already rejects those pixels. All 36 paired probes remained measurable with both guards. An additional diagnostic checked whether any training camera saw a triangle centroid on the control mesh front surface within 0.5% and had trusted D2 depth within 1% of that centroid. This found one of the ten removed spoke faces and two of the 96 frontmost faces exposed in openings in the same sector. An unconditional veto based on that check would also protect some false surfaces. Keep both diagnostics off the default pipeline. For the remaining spoke losses, inspect which stereo neighbors support the deeper observations across frames 47, 48, 56 and 57. [Per-view vote function](../../../python/turntable_mesh_free_space.py) · [Second sector annotations](../ssr-5-sector-300-annotations.json)

The raw and recalibrated map headers list the same view IDs for each of those four cameras. Frames 47 and 48 share three stereo neighbors, as do frames 56 and 57. Within each pair, the two reference cameras are also stereo neighbors of each other. The original audit counted one extra ID by reading part of the first intrinsic coefficient and incorrectly reported frame 1 as a shared neighbor. The count includes the reference ID. A regression test now covers this layout for both `D2` and `DR`. The maps lack a per-pixel view channel, so their header lists cannot establish which neighbor contributed to a disputed depth. [OpenMVS depth-map serialization](https://github.com/cdcseacave/openMVS/blob/develop/libs/MVS/DepthMap.cpp) · [Decoder test](../../../python/test_turntable_free_space.py)

**2026-12-04. Native PCL edge guard on both `ssr-5` holdouts.** Built `pcl_depth_edges` against Homebrew PCL 1.15.1 on Apple Silicon. The helper uses PCL `OrganizedEdgeBase<PointXYZ, Label>` and its `EDGELABEL_OCCLUDED` edges with a 2% camera-space depth threshold. Zero and non-finite depth are passed to PCL as NaN. OpenCV dilates the far-side edge mask by the chosen radius, and the trim withdraws clear-space votes at those pixels. The frozen maps, confidence admission, baseline mesh, and vote rules match the preceding experiment. [Native helper](../../../CPP/PclDepthEdges/main.cpp) · [PCL edge API](https://pointclouds.org/documentation/classpcl_1_1_organized_edge_base.html)

| Held-out sector | Guard | Triangles removed | Opening pixels covered | Spoke pixels covered | Paired spoke depth P90 |
| --- | --- | ---: | ---: | ---: | ---: |
| 30–80° | None | 198,754 | 1,217 / 1,568 | 3,644 / 3,644 | 0.0581 |
| 30–80° | PCL 1 pixel | 178,683 | 1,217 / 1,568 | 3,644 / 3,644 | 0.0581 |
| 30–80° | PCL 2 pixels | 153,536 | 1,218 / 1,568 | 3,644 / 3,644 | 0.0581 |
| 300–350° | None | 214,763 | 1,852 / 2,339 | 4,525 / 4,535 | 0.0575 |
| 300–350° | PCL 1 pixel | 191,349 | 1,852 / 2,339 | 4,527 / 4,535 | 0.0575 |
| 300–350° | PCL 2 pixels | 160,912 | 1,860 / 2,339 | 4,528 / 4,535 | 0.0575 |

PCL and the OpenCV prototype give the same held-out coverage and P90 at each radius. The different triangle counts reflect different edge masks. A one-pixel radius is the default when selecting PCL for this experimental trim. The native test checks that PCL suppresses a trusted patch on the far side of a synthetic depth step and preserves trusted patches on the near side and beyond the guard.

Also applied the one-pixel guard to the 72-map full-turn RGB workspace and the full RGB plus Dense-support mesh. Used the same 0.65 cutoff as the full-turn depth-space comparison and omitted `--match-raw-confidence`. The resulting mesh is byte-for-byte identical to the full-turn depth trim without PCL. Both removed 376 faces and covered 1,322 of 3,907 opening pixels and all 8,179 spoke pixels. The full-turn labels are in-sample and use a confidence cutoff with a much smaller patch count.

Reproduce using the calibrated and raw workspaces and combined mesh from the previous experiment.

```bash
cmake -S CPP/PclDepthEdges -B build/pcl_depth_edges -DCMAKE_BUILD_TYPE=Release
cmake --build build/pcl_depth_edges
SPG_PCL_DEPTH_EDGES="$PWD/build/pcl_depth_edges/pcl_depth_edges" \
    python3 -m unittest discover -s python -p 'test_*.py'
OPENBLAS_NUM_THREADS=1 python3 python/turntable_mesh_free_space.py \
    "$project_dir" "$calibrated_dir" "$combined_ply" "$pcl_ply" \
    --depth-space-only --match-raw-confidence "$rgb_dir" \
    --pcl-depth-edges build/pcl_depth_edges/pcl_depth_edges --pcl-edge-radius 1
```

**2026-12-04. Stereo neighbor spacing on four `ssr-5` views.** Re-estimated the 63 training maps for the `[300°, 350°)` holdout on the same OpenMVS CPU build. Made two runs with the original neighbors, one with a moderate angular baseline, and one with a wider baseline. Only the rows for frames 47, 48, 56 and 57 changed between configurations. All four reference images, masks, poses and image resolution were fixed. Each map used five stereo neighbors. The two alternatives excluded the four target frames from one another's neighbor lists and used disjoint lists within each adjacent pair. Decoded the raw map headers before calibration to verify the actual assignments and checked that the other 59 lists were identical.

| Reference | Original neighbors in order | Moderate | Wide |
| --- | --- | --- | --- |
| 47 | 46, 48, 45, 49, 44 | 45, 49, 43, 51, 41 | 43, 51, 41, 53, 39 |
| 48 | 47, 49, 46, 50, 45 | 46, 50, 44, 52, 42 | 44, 52, 42, 54, 40 |
| 56 | 55, 57, 54, 58, 53 | 54, 58, 52, 60, 50 | 52, 60, 50, 46, 44 |
| 57 | 56, 58, 55, 59, 54 | 55, 59, 53, 61, 51 | 53, 61, 51, 49, 45 |

The median absolute angular separation was 9.2° in the control, 19.6° in the moderate variant, and 30.2° in the wide variant. The maximum separations were 15.2°, 30.3°, and 60.6° respectively. The two geometric iterations let a changed map affect other maps. Comparing common valid raw depths across the two control runs, median per-map relative change P90 across the other 59 views was 1.79%. It was 1.85% for the moderate run and 1.90% for the wide run against the first control. On the four modified maps, this P90 ranged from 1.54–2.93% on the repeat, 3.57–6.60% on the moderate run, and 18.29–33.78% on the wide run.

| Re-estimation | Median signed centroid depth vs fixed mesh | Centroids within 1% | All seven raw samples deeper by over 2% | Votes after confidence and PCL checks |
| --- | ---: | ---: | ---: | ---: |
| Control | +3.49% | 0 / 29 | 29 / 29 | 25 / 29 |
| Control repeat | +3.44% | 0 / 29 | 29 / 29 | 26 / 29 |
| Moderate | +3.50% | 0 / 29 | 27 / 29 | 7 / 29 |
| Wide | +3.22% | 11 / 29 | 17 / 29 | 7 / 29 |

The 29 face/view pairs are the previously observed votes on the marked spokes. All 29 centroids had valid raw depth in every run. These correlated measurements diagnose the selected failure and compare against the fixed mesh. They do not establish global or absolute shape accuracy.

Applied the same RGB filtering, downstream stereo graph and fusion flags to all four runs. For the fixed-mesh trim used a separate confidence recalibration with the original neighbor graph, the same within-view raw/calibrated patch budget rule and the one-pixel PCL guard. In the fused cloud and on the fixed mesh, scored the labeled held-out frames and the same 25 triangulated spoke probes. Depth P90 is in scene units.

| Variant | Dense points | Opening pixels with Dense points / 2,339 | Spoke pixels with Dense points / 4,535 | Nearest Dense point P90 | Frontmost Dense point P90 | Opening pixels covered after trim / 2,339 | Spoke pixels covered after trim / 4,535 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Control | 185,801 | 656 | 4,502 | 0.0654 | 0.0887 | 1,849 | 4,524 |
| Control repeat | 177,310 | 666 | 4,513 | 0.0491 | 0.1053 | 1,862 | 4,521 |
| Moderate | 167,956 | 657 | 4,474 | 0.0470 | 0.1040 | 1,849 | 4,527 |
| Wide | 174,132 | 561 | 4,488 | 0.0974 | 0.0789 | 1,897 | 4,531 |

P90 of the frontmost surface on the trimmed fixed mesh was 0.0575 in all four runs. In five random subsamples at the wide cloud's point count, the control covered 621–655 opening pixels and the repeat covered 643–666. The wide cloud therefore cleared more of the openings than the equal-count samples. Its nearest-projection error increased and some spoke support was lost. The direction of the effect depends on which layer of the projected cloud is measured.

Swapped only the four complete RGB-filtered maps between the original and wide runs. With the wide maps for just those four frames, the control cloud covered 660 opening pixels and 4,503 spoke pixels. With the original maps for those four frames, the wide cloud still covered only 557 opening pixels and 4,480 spoke pixels. The change in projected opening coverage depends on maps outside the four modified neighbor rows. Their two geometric passes and stochastic re-estimation were both active. In a separate swap of the raw/calibrated pairs for the fixed-mesh trim, the control plus four wide maps covered 1,857 opening and 4,529 spoke pixels. The wide run plus four control maps covered 1,849 opening and 4,521 spoke pixels. Leave the original neighbor policy in the pipeline. The wider angle merits local comparison where false foreground layers are measurable.

Reproduce with fresh copies of the `300–350` split, `model_colmap.mvs`, `dense` images, masks and `turntable_neighbors.txt`. Replace the four rows using the table and the OpenMVS image indices from the split's training order. Keep the other rows and start each estimator run without cached depth maps. Run inside each workspace so the relative mask and neighbor paths resolve.

```bash
"$openmvs_bin/DensifyPointCloud" --input-file model_colmap.mvs --working-folder "$PWD" \
    --output-file maps.mvs --view-neighbors-file turntable_neighbors.txt \
    --mask-path openmvs_masks --ignore-mask-label 0 --max-resolution 1024 --roi-border 10 \
    --gpu-device cpu --max-threads 6 --fusion-mode 1 --geometric-iters 2
```

Use the preceding RGB and calibration commands with a common copy of the original neighbor file for downstream processing. The fixed-mesh comparison uses the same `combined_ply` throughout, and the fused comparison uses freshly fused points from each RGB-filtered workspace. Compare nearest and frontmost cloud depth within a 1.5-pixel radius of the same 25 reserved spoke tracks. [Depth view ID decoder](../../../python/turntable_free_space.py) · [Holdout setup and scores](01-rotation-flow-fusion.md#comments)

**2026-12-04. Triangulation directly on the depth maps with PCL.** Used the original RGB-filtered 640 × 360 OpenMVS maps from both holdouts. Valid depth with raw confidence of at least 0.65 was backprojected into the source camera frame. The native PCL 1.15.1 helper used `OrganizedFastMesh` with an adaptive diagonal, adjacent pixels, and a maximum 3D edge length of 2% of the larger camera Z at the edge ends. In this PCL version, the maximum edge length determines acceptance in its shadow check. Missing depth was passed as NaN. The local meshes were transformed into the wheel frame with the saved poses. A second variant kept triangles only when all three vertices matched valid trusted depth within 1% in the same input view 30–60° away. The check samples the nearest depth pixel. Both variants assemble triangles from the input views. They can retain separate surfaces at the same location. [PCL implementation](https://pointclouds.org/documentation/organized__fast__mesh_8h_source.html) · [Native helper](../../../CPP/PclDepthEdges/triangles.cpp) · [Reconstruction script](../../../python/turntable_pcl_mesh.py)

| Held-out sector | Mesh | Triangles | Opening pixels covered | Spoke pixels covered | Paired spoke depth P90 |
| --- | --- | ---: | ---: | ---: | ---: |
| 30–80° | Poisson + depth trim with PCL edge guard | 1,296,775 | 1,217 / 1,568 | 3,644 / 3,644 | 0.0581 |
| 30–80° | PCL local triangles | 6,201,498 | 1,280 / 1,568 | 3,644 / 3,644 | 0.2846 |
| 30–80° | PCL + second-view agreement | 3,155,439 | 637 / 1,568 | 3,632 / 3,644 | 0.0843 |
| 30–80° | PCL + second-view agreement + free-space trim | 2,805,606 | 450 / 1,568 | 3,632 / 3,644 | 0.0765 |
| 300–350° | Poisson + depth trim with PCL edge guard | 1,317,807 | 1,852 / 2,339 | 4,527 / 4,535 | 0.0575 |
| 300–350° | PCL local triangles | 6,311,424 | 1,652 / 2,339 | 4,535 / 4,535 | 0.2496 |
| 300–350° | PCL + second-view agreement | 3,375,713 | 465 / 2,339 | 4,523 / 4,535 | 0.1019 |
| 300–350° | PCL + second-view agreement + free-space trim | 3,009,827 | 261 / 2,339 | 4,520 / 4,535 | 0.0834 |

All variants kept the same 11 and 25 triangulated probes measurable. The PCL mesh with agreement and free-space trim had substantially fewer blocked opening pixels, with slightly lower spoke coverage and higher frontmost depth P90 in scene units. Applied the same original RGB-filtered fused cloud as an independent support filter to the agreement-only meshes. That removed 7,719 and 5,867 triangles, reduced opening coverage by 2 and 18 pixels, and left spoke coverage and P90 unchanged.

Measured the frontmost intersection from each input view separately at every held-out spoke probe. After agreement, 10 of 11 and 25 of 25 probes still had at least one intersection deeper by more than 1% than the first intersection. The median number of contributing source views within 1% of the first intersection was 7 and 19. The older Poisson mesh has lower frontmost depth error. The local triangle meshes remain an experimental control while a method for merging compatible depth layers is evaluated.

Reproduce using the original RGB-filtered workspace for each fold and the existing native PCL build. The two reprojection checks use training views only.

```bash
OPENBLAS_NUM_THREADS=1 python3 python/turntable_pcl_mesh.py \
    "$rgb_dir" "$confirmed_ply" --pcl-triangles build/pcl_depth_edges/pcl_depth_triangles
OPENBLAS_NUM_THREADS=1 python3 python/turntable_pcl_mesh.py \
    "$rgb_dir" "$local_ply" --pcl-triangles build/pcl_depth_edges/pcl_depth_triangles --single-view
OPENBLAS_NUM_THREADS=1 python3 python/turntable_mesh_free_space.py \
    "$project_dir" "$calibrated_dir" "$confirmed_ply" "$trimmed_ply" \
    --depth-space-only --match-raw-confidence "$rgb_dir" \
    --pcl-depth-edges build/pcl_depth_edges/pcl_depth_edges
```

The mesh command reports triangle counts by input view in file order, so a scorer can reconstruct which view contributed each depth layer. The native and Python tests exercise missing depth, a large depth step, agreement in the same separated view, and a source view with zero faces. [Tests](../../../python/test_turntable_pcl_mesh.py)

**2026-12-04. Narrow-band TSDF fusion of the confirmed PCL depths.** Used the agreement-only PCL mesh and its per-view triangle counts for each fold. Reprojected each view's retained vertices into its original training depth map, verified the camera-Z values, and kept those depth pixels. The fusion volume follows the 3D bounds of those vertices. Only voxels within a dilated neighborhood of the samples are evaluated. A training view contributes measured camera Z minus voxel camera Z when the nearest projected depth pixel has a retained measurement and the magnitude of the residual is within the band. Each 30° sector contributes its own average residual to the field. A voxel needs samples from two nonadjacent sectors. Marching Cubes from scikit-image 0.26.0 extracts the zero surface in cells whose eight corners all meet this support rule. The two holdout sectors contributed no input depths. [Volumetric integration](https://graphics.stanford.edu/papers/volrange/paper_1_level/paper.html) · [Marching Cubes mask implementation](https://raw.githubusercontent.com/scikit-image/scikit-image/v0.26.0/src/skimage/measure/_marching_cubes_lewiner_cy.pyx) · [TSDF experiment](../../../python/turntable_tsdf.py)

| Held-out sector | Mesh or voxel / band half-width | Triangles | Opening pixels covered | Spoke pixels covered | Measurable probes | Paired depth P90 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 30–80° | Poisson + depth trim | 1,296,775 | 1,217 / 1,568 | 3,644 / 3,644 | 11 / 11 | 0.0534 |
| 30–80° | PCL + agreement + free-space trim | 2,805,606 | 450 / 1,568 | 3,632 / 3,644 | 11 / 11 | 0.0781 |
| 30–80° | TSDF 0.0075 / 0.03 | 317,426 | 129 / 1,568 | 3,088 / 3,644 | 10 / 11 | 0.0725 |
| 30–80° | TSDF 0.0075 / 0.06 | 391,971 | 176 / 1,568 | 3,512 / 3,644 | 10 / 11 | 0.0451 |
| 30–80° | TSDF 0.005 / 0.06 | 1,169,405 | 206 / 1,568 | 3,538 / 3,644 | 10 / 11 | 0.0425 |
| 300–350° | Poisson + depth trim | 1,317,807 | 1,852 / 2,339 | 4,527 / 4,535 | 25 / 25 | 0.0575 |
| 300–350° | PCL + agreement + free-space trim | 3,009,827 | 261 / 2,339 | 4,520 / 4,535 | 25 / 25 | 0.0834 |
| 300–350° | TSDF 0.0075 / 0.03 | 331,581 | 76 / 2,339 | 3,925 / 4,535 | 25 / 25 | 0.0414 |
| 300–350° | TSDF 0.0075 / 0.06 | 397,845 | 47 / 2,339 | 4,267 / 4,535 | 25 / 25 | 0.0500 |
| 300–350° | TSDF 0.005 / 0.06 | 1,182,609 | 59 / 2,339 | 4,351 / 4,535 | 25 / 25 | 0.0500 |

Depth P90 uses the same measurable intersection of 10 and 25 probes across all methods. The first sector has one probe visible in both reference meshes with no TSDF intersection. Its reference P90 values differ from the preceding table, which used all 11 probes. Distances are in scene units.

Widening the band at fixed voxel size increased spoke coverage from 84.7% and 86.5% to 96.4% and 94.1%. The finer grid at the wider band added 26 and 84 more spoke pixels and tripled the triangle count. Both wider-band variants kept more of the openings visible and had lower paired spoke P90 than the two controls. They also had lower spoke coverage. The wider-band 0.0075 meshes had 5,834 and 5,948 connected components, with 85.8% and 86.8% of faces in the largest component. The finer meshes had 15,648 and 16,035 components, and 85.0% and 85.2% of their faces in the largest component. TSDF remains a separate experiment. The remaining gaps and fragments should be evaluated with sector provenance at the zero crossing before deciding how to recover spoke coverage.

Reproduce with the agreement-only `confirmed_ply` and its JSON report from the previous experiment. Use the same original RGB-filtered map workspace. The two other variants in the table use `--truncation 0.03` or `--voxel 0.005`, with distinct output paths.

```bash
OPENBLAS_NUM_THREADS=1 python3 python/turntable_tsdf.py \
    "$rgb_dir" "$confirmed_ply" "$confirmed_report" "$tsdf_ply" \
    --voxel 0.0075 --truncation 0.06
```

The regression tests exercise sector weighting and preservation of an unobserved gap during extraction. [Tests](../../../python/test_turntable_tsdf.py)

**2026-12-04. TSDF boundary recovery and free-space trim.** Kept the same confirmed input maps, voxel size 0.005, band half-width 0.06, sector-weighted distance field, and held-out views. Varied the extraction mask before Marching Cubes. All variants require a measured TSDF at every cube corner. The baseline also requires nonadjacent sector support at every corner.

- **Edge corroboration** adds a cell if each sign-changing edge shares two nonadjacent sectors at both ends and at least one shared sector independently changes sign in the aggregate field's direction.
- **Cell corroboration** also admits a single unambiguous surface within the cell when each crossing has an independent sign change and the crossings together draw support from two nonadjacent sectors. Cells with ambiguous face connections or multiple crossing loops require the original edge rule.
- **Observed corners** allows a single sector at a corner. Ran a separate free-space trim on that mesh with the saved raw and calibrated depth maps and the one-pixel PCL edge guard. This checks each triangle against depth that is reliably farther in two nonadjacent sectors.

| Held-out sector | Variant | Triangles | Opening pixels covered | Spoke pixels covered | Measurable probes | Paired depth P90 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 30–80° | Baseline TSDF | 1,169,405 | 206 / 1,568 | 3,538 / 3,644 | 10 / 11 | 0.0425 |
| 30–80° | Edge corroboration | 1,172,559 | 206 / 1,568 | 3,540 / 3,644 | 10 / 11 | 0.0425 |
| 30–80° | Cell corroboration | 1,177,357 | 209 / 1,568 | 3,546 / 3,644 | 10 / 11 | 0.0425 |
| 30–80° | Observed corners | 1,841,268 | 400 / 1,568 | 3,633 / 3,644 | 11 / 11 | 0.0453 |
| 30–80° | Observed corners + free-space trim | 1,364,641 | 155 / 1,568 | 3,617 / 3,644 | 11 / 11 | 0.0207 |
| 300–350° | Baseline TSDF | 1,182,609 | 59 / 2,339 | 4,351 / 4,535 | 25 / 25 | 0.0500 |
| 300–350° | Edge corroboration | 1,185,666 | 59 / 2,339 | 4,354 / 4,535 | 25 / 25 | 0.0500 |
| 300–350° | Cell corroboration | 1,190,622 | 61 / 2,339 | 4,355 / 4,535 | 25 / 25 | 0.0500 |
| 300–350° | Observed corners | 1,852,918 | 178 / 2,339 | 4,522 / 4,535 | 25 / 25 | 0.0500 |
| 300–350° | Observed corners + free-space trim | 1,379,776 | 129 / 2,339 | 4,447 / 4,535 | 25 / 25 | 0.0492 |

P90 in the table uses the same 10 and 25 probes across variants. Using all 11 and 25 probes shared with the trimmed Poisson and PCL meshes, observed corners plus free-space trim gives P90 of 0.0402 and 0.0492 scene units. Trimmed Poisson gives 0.0581 and 0.0575, and trimmed PCL gives 0.0765 and 0.0834. The previously missing probe at frame 12, pixel (357, 210), was recovered at depth 3.2589 against reference depth 3.3055. At the reference 3D position, five views from three angular bins contributed within the TSDF band. Their source depths lay 0.009–0.044 scene units in front of the reference along their camera axes.

The strict edge rule recovered 2,358 and 2,250 cells. Cell corroboration recovered 4,687 and 4,673. Among 312,119 and 311,323 fully observed boundary cells with a sign change, 296,360 and 295,923 lacked two shared nonadjacent sectors on at least one intersected edge. Another 13,401 and 13,150 had the sector pairs but lacked a matching individual sign change. About 199,000 and 194,000 other cells had both observed signs and at least one unknown corner. These counts cover the complete reconstructed training volume. The free-space trim of the observed-corner mesh retained approximately 84% of faces in the largest connected component in each fold. Fragments and a coverage tradeoff remain. The benchmark uses two angular sectors from one recording.

Reproduce from the frozen PCL depth workspaces and the previous TSDF command. Pass `--recover-boundary edge`, `--recover-boundary cell`, or `--recover-boundary observed` for the extraction comparisons. For the last table row of each sector, use its observed-corner output in the existing trim.

```bash
OPENBLAS_NUM_THREADS=1 python3 python/turntable_tsdf.py \
    "$rgb_dir" "$confirmed_ply" "$confirmed_report" "$observed_ply" \
    --voxel 0.005 --truncation 0.06 --recover-boundary observed
OPENBLAS_NUM_THREADS=1 python3 python/turntable_mesh_free_space.py \
    "$project_dir" "$calibrated_dir" "$observed_ply" "$trimmed_ply" \
    --depth-space-only --match-raw-confidence "$rgb_dir" \
    --pcl-depth-edges build/pcl_depth_edges/pcl_depth_edges
```

Tests cover recovery with single-sector corners, rejection of aggregate sign changes without direct sector evidence, and cell corroboration on a single crossing surface. The direct CLI observed mode reproduced the observed-corner control byte-for-byte on the first fold. [Tests](../../../python/test_turntable_tsdf.py)

**2026-12-04. Edge-connected component cleanup after TSDF.** Used the two observed-corner meshes after the PCL-guarded free-space trim above. First replayed the RGB-only free-space test against the training maps. It removed 1,334 and 1,710 faces with identical held-out opening coverage, spoke coverage, and P90. Then grouped faces by shared edges and measured the sum of their 3D triangle areas. One shared vertex does not connect two components. Tested area cutoffs of 4, 16, and 64 times the square of the 0.005 voxel size. The largest-component control uses the greatest total surface area. Vertex locations and properties are preserved. [Component filter](../../../python/turntable_mesh_components.py) · [Tests](../../../python/test_turntable_mesh_components.py)

| Held-out sector | Variant | Components | Triangles | Opening pixels covered | Spoke pixels covered |
| --- | --- | ---: | ---: | ---: | ---: |
| 30–80° | TSDF control | 18,839 | 1,364,641 | 155 / 1,568 | 3,617 / 3,644 |
| 30–80° | RGB trim | 18,821 | 1,363,307 | 155 / 1,568 | 3,617 / 3,644 |
| 30–80° | RGB trim + area ≥ 0.0001 | 1,913 | 1,267,177 | 146 / 1,568 | 3,615 / 3,644 |
| 30–80° | RGB trim + area ≥ 0.0004 | 432 | 1,228,906 | 136 / 1,568 | 3,607 / 3,644 |
| 30–80° | RGB trim + area ≥ 0.0016 | 100 | 1,197,873 | 129 / 1,568 | 3,593 / 3,644 |
| 30–80° | RGB trim + largest | 1 | 1,133,778 | 128 / 1,568 | 3,591 / 3,644 |
| 300–350° | TSDF control | 18,580 | 1,379,776 | 129 / 2,339 | 4,447 / 4,535 |
| 300–350° | RGB trim | 18,557 | 1,378,066 | 129 / 2,339 | 4,447 / 4,535 |
| 300–350° | RGB trim + area ≥ 0.0001 | 1,798 | 1,283,207 | 119 / 2,339 | 4,436 / 4,535 |
| 300–350° | RGB trim + area ≥ 0.0004 | 415 | 1,247,939 | 111 / 2,339 | 4,428 / 4,535 |
| 300–350° | RGB trim + area ≥ 0.0016 | 100 | 1,218,244 | 111 / 2,339 | 4,409 / 4,535 |
| 300–350° | RGB trim + largest | 1 | 1,141,272 | 111 / 2,339 | 4,378 / 4,535 |

The same 11 and 25 probes stayed measurable in every variant. Frontmost depth P90 stayed at 0.0402 and 0.0492 scene units. The largest component alone still covers 83% and 86% of the pixels blocked in the TSDF control. Binary raster coverage counts any triangle intersecting the ray, including a main-component face behind a small fragment. The component filter therefore addresses detached fragments and leaves most of the opening obstruction to a separate surface audit.

Mapped retained faces back to their pre-RGB component IDs. The RGB pass separated 223 and 157 faces from the original largest component. Of those, 153 and 78 entered components below the 0.0004 cutoff. Applying that cutoff directly to the TSDF control gave 432 and 412 components, with the same spoke coverage, opening coverage, and P90 as applying it after RGB. Use the direct component filter for this cleanup benchmark. These are projection measurements on two sectors of a single recording.

Reproduce from the observed-corner TSDF mesh after the PCL-guarded depth trim. The area threshold is in squared scene units. Run the RGB-only command from the earlier mesh experiment as a separate control.

```bash
python3 python/turntable_mesh_components.py "$trimmed_ply" "$filtered_ply" --min-area 0.0004
python3 python/turntable_mesh_components.py "$trimmed_ply" "$largest_ply" --largest
```

### Mixed RGB and depth free-space votes

**2026-12-04.** For each face, merge the RGB and depth free-space sector masks before checking for nonadjacent 30° sectors. Each source still requires all seven face samples to pass in a single view. In the two training folds, 16,462 and 24,504 faces met the angular requirement only after merging the masks. Before component filtering, the ray audit attributed 5 and 8 fully reopened labeled pixels to those faces. It found no affected opening pixel with a removed first hit and a surviving deeper hit. Six pixels in the second fold had a removed layer behind surviving geometry. No labeled spoke pixels became uncovered in that audit.

| Held-out sector | Votes before area filter | Triangles after area filter | Opening pixels covered | Spoke pixels covered | Matched depth probes | P90 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 30–80° | Depth | 1,230,204 | 136 / 1,568 | 3,607 / 3,644 | 11 / 11 | 0.0402 |
| 30–80° | RGB and depth | 1,212,529 | 130 / 1,568 | 3,607 / 3,644 | 11 / 11 | 0.0402 |
| 300–350° | Depth | 1,249,472 | 111 / 2,339 | 4,428 / 4,535 | 25 / 25 | 0.0492 |
| 300–350° | RGB and depth | 1,223,240 | 100 / 2,339 | 4,428 / 4,535 | 25 / 25 | 0.0492 |

Use the same observed-corner meshes and frozen RGB-filtered and calibrated depth maps from the previous holdout. Compare with `--depth-space-only`, applying the same squared-area cutoff to both outputs.

```bash
OPENBLAS_NUM_THREADS=1 python3 python/turntable_mesh_free_space.py \
    "$project_dir" "$calibrated_dir" "$observed_ply" "$mixed_ply" \
    --combine-free-space --match-raw-confidence "$rgb_dir" \
    --pcl-depth-edges build/pcl_depth_edges/pcl_depth_edges
python3 python/turntable_mesh_components.py "$mixed_ply" "$cleaned_ply" --min-area 0.0004
```

For visual review, reconstructed the full 72-view `ssr-5` rotation with OpenMVS 2.4.0 (`8dad1e7`), using the saved poses, masks, and stereo neighbors. Depth generation used `--gpu-device cpu --max-threads 8 --fusion-mode 1 --geometric-iters 2`. Applied RGB filtering, PCL depth-map corroboration, observed-corner TSDF at voxel size 0.005 and truncation 0.06, then the mixed trim and the 0.0004 component cutoff. Confidence recalibration used `--geometric-iters 0 --postprocess-dmaps 8` on copied RGB-filtered maps. The project’s `experiments/tsdf.ply` contains 626,906 vertices and 1,148,307 triangles in 469 components. The **TSDF** tab loads that file after **Dense**. The project’s **Mesh** tab shows the geometry used by **Texture**. The full rotation supplies a visual comparison. The quantitative comparison above uses two reserved sectors from one recording. [Mixed vote test](../../../python/test_turntable_mesh_free_space.py) · [Preview test](../../../test/scene_viewer_test.dart)

### COLMAP advancing front with OpenMVS visibility

**2026-12-05.** Fed both archived RGB-only holdout clouds (`prior4-rgb.ply`) to COLMAP 4.2.1 advancing front, with both visibility passes enabled or disabled. The Poisson + SurfaceTrimmer controls above use the same clouds. The converter preserves point order, XYZ, RGB, and normals and writes OpenMVS view provenance to `fused.ply.vis`. OpenMVS lists use the training image import order. COLMAP expects positions in `RegImageIds()` for the loaded sparse reconstruction, which the native helper reads directly. The two clouds supplied 621,143 and 635,664 rays, exclusively from training cameras. The runs used the defaults `max_edge_length=1` and `visibility_ray_trim_offset=0.1` in scene units. The visibility runs took about 14 seconds each on the M4 Max. [Workspace converter](../experiments/advancing-front/prepare_advancing_front.py) · [COLMAP implementation](https://github.com/colmap/colmap/blob/4.2.1/src/colmap/mvs/advancing_front_meshing.cc#L283-L357)

| Holdout | Mesh | Triangles | Opening pixels occupied | Spoke pixels covered | Depth P90, scene units |
| --- | --- | ---: | ---: | ---: | ---: |
| 30–80° | Poisson + SurfaceTrimmer | 1,516,362 | 1,568 / 1,568 | 3,644 / 3,644 | 0.0715 |
| 30–80° | Advancing front | 315,716 | 1,299 / 1,568 | 3,640 / 3,644 | 0.0930 |
| 30–80° | Advancing front + visibility | 305,078 | 1,000 / 1,568 | 3,638 / 3,644 | 0.0666 |
| 300–350° | Poisson + SurfaceTrimmer | 1,548,520 | 2,309 / 2,339 | 4,535 / 4,535 | 0.0575 |
| 300–350° | Advancing front | 328,997 | 1,586 / 2,339 | 4,497 / 4,535 | 0.0677 |
| 300–350° | Advancing front + visibility | 316,671 | 1,202 / 2,339 | 4,444 / 4,535 | 0.0677 |

Rasterized the frontmost surface in each 640 × 360 annotated holdout view, using the saved pinhole poses and sampling through pixel centers. Counted intersections in the spoke and opening polygons. For P90, sampled the rounded source coordinates of the same 11 and 25 independent tracks and compared the frontmost surface to the stored triangulated depths. All probes were measurable in all three meshes. Visibility filtering removed 299 and 384 occupied opening pixels compared with advancing front alone. The earlier TSDF plus mixed free-space pass on the same holdouts used depth maps as input and still achieved lower opening occupancy (130 and 100 pixels) and depth P90 (0.0402 and 0.0492). [TSDF results](#mixed-rgb-and-depth-free-space-votes)

The application uses the Bundler export's `order.list.txt` for the registered image order. The exporter and mesher on COLMAP 4.2.1 enumerate images using `RegImageIds()` on the same sparse workspace. Bundler avoids a build-time dependency on COLMAP headers. For OpenMVS, use the actual image record order, preferring binary when both formats are present. [Application converter](../../../python/turntable_advancing_front.py) · [COLMAP Bundler order](https://github.com/colmap/colmap/blob/4.2.1/src/colmap/scene/reconstruction_io.cc#L297-L335)

Set `holdout_dir` to the output of the RGB filtering experiment above and `mesh_run` to a fresh folder with an existing parent directory. Run this for each RGB-filtered holdout.

```sh
scripts=.scratch/turntable-dense-accuracy/experiments/advancing-front
python3 "$scripts/prepare_advancing_front.py" "$holdout_dir/prior4-rgb.ply" \
  "$holdout_dir" "$mesh_run"
for visibility in 0 1; do
  colmap advancing_front_mesher --input_path "$mesh_run" \
    --output_path "$mesh_run/front-$visibility.ply" \
    --AdvancingFrontMeshing.num_threads 4 \
    --AdvancingFrontMeshing.visibility_filtering "$visibility" \
    --AdvancingFrontMeshing.visibility_post_filtering "$visibility"
done
```

**Application integration.** **Mesh → Advancing front** reuses a completed turntable Dense cloud and displays its mesh beside the existing pipeline surface. The application script built 555,679 triangles from the full 72-view `ssr-5` Dense cloud. The preview becomes unavailable after the Dense cloud changes and can then be rebuilt. [Mesh preview test](../../../test/scene_viewer_test.dart)

### Five-spoke symmetry on the saved Dense cloud

Held out each spatial spoke in turn and rotated the four donor sectors onto the same XY grid. Used the original Dense +Z axis and a phase of 8.8°, estimated from the RGB spoke polygons in frame 10 on the plane `z = 0.12`. The selected face band spans radii `0.33–0.65` and axial coordinates `0.02–0.23` in scene units. It excludes the central bolt pattern and outer flange. Each physical spoke can contribute one median depth per cell. Accept a height when at least three donor votes span at most 0.035 scene units. For augmentation, use only cells with no points in the selected band of the held-out sector.

With 0.01-unit cells, the initial rule produced predictions with measurable target depth in 303 of 7,839 observed cells across the five folds, with axial P90 ranging from 0.0382 to 0.0466 scene units. In the simulated central gap (`r = 0.40–0.62`, within 8° of the spoke center), all 155 reference cells had points in at least three donor sectors. Depth spread left fewer than three admissible votes in every reference cell. Doubling the pitch to 0.02 also left the central gap unsupported.

The upper-layer variant uses the uppermost half-tolerance band in ambiguous cells and requires two points in that band. It predicted the depth of 587 of 1,157 reference cells in the simulated gap (50.7%). The axial P90 across the five gaps ranged from 0.0329 to 0.0456. Each variant defines the eligible reference depths by its own layer rule. The folds measure spatial predictability within the same reconstruction.

For real additions, projected the baseline and augmented clouds onto five annotated RGB views at 640 × 360 using the same 1.5 px occupancy radius. All variants occupied the baseline's 6,978 of 6,978 spoke pixels. Used 22 other images for BRIA-seeded RGB free-space vetoes and reserved frame 10 separately for the phase. The 36° control applied that fixed rotation to the same number of proposed points from each variant. The measured window count includes any projected point within the pixel radius.

| Variant | Proposed points added | Occupied opening pixels out of 3,356 |
| --- | ---: | ---: |
| Dense baseline | 0 | 2,912 |
| Symmetry, 0.01-unit grid | 245 | 2,936 |
| Symmetry, 0.01-unit grid + RGB veto | 233 | 2,936 |
| Same fine-grid points shifted by 36° | 245 | 2,917 |
| Symmetry, 0.02-unit grid + RGB veto | 46 | 2,912 |
| Upper-layer symmetry | 308 | 2,943 |
| Upper-layer symmetry + RGB veto | 293 | 2,939 |

Use the upper-layer prediction as a diagnostic for gaps on known spoke surfaces. An automatic fill needs a positive face-surface check or correspondence at the candidate position in addition to background rejection. [Experiment and tests](../experiments/spoke-symmetry/)

Reproduce from the repository root with NumPy, OpenCV, and SciPy:

```sh
suite=.scratch/turntable-dense-accuracy
PYTHONPATH=python python3 python/turntable_spoke_symmetry.py \
  "$project_dir" "$new_output_dir" \
  "$suite/ssr-5-sector-annotations.json" "$suite/ssr-5-sector-300-annotations.json" \
  --phase 8.8 --phase-frame frame_0010.png --pitch 0.01 --tolerance 0.035 \
  --radius 0.33 0.65 --axial 0.02 0.23 --front-layer
PYTHONPATH=python python3 -m unittest discover -s "$suite/experiments/spoke-symmetry"
```

**Application integration.** **Dense → Wheel analysis → Check five-spoke symmetry** estimates the phase from occupied Dense cells in two radial bands. The reported folds are conditional on that shared phase. It displays the simulated-gap results and stores candidate PLYs with a separate RGB-veto result when the matching RGB workspace is available. [Application entry point](../../../python/turntable_wheel_analysis.py)

The macOS application's bundled runner processed the original `ssr-5` cloud with an automatic phase of 6.68°. It predicted 522 of 1,102 eligible cells in the simulated gaps and retained 282 of 304 proposals after the RGB veto. This run uses the automatic phase and scaled crop. The manually phased run above supplies the independently annotated RGB comparison.

### Opening coverage in the saved application projects

Rasterized the saved decimated meshes with their own Dense pinhole cameras at 640 × 360. A labeled mesh pixel counts as occupied if its ray intersects the surface. The Dense occupancy counts use projected points within 1.5 px. These six annotated frames contributed to the full-turn reconstructions. The TSDF preview incorporates RGB rejection and other changes, so the saved-file comparison measures the combined effect of that branch.

| Saved artifact | Opening pixels occupied (out of 3,907) | Spoke pixels occupied (out of 8,179) |
| --- | ---: | ---: |
| Original Dense cloud | 3,386 | 8,179 |
| Pipeline mesh | 3,907 | 8,179 |
| Refined-pose pipeline mesh | 3,903 | 8,179 |
| Rim-refined-mask pipeline mesh | 3,907 | 8,179 |
| TSDF preview | 95 | 7,997 |

Outer rim clipping removed a slice of background near the table, and the standard mesh still covered the labeled interior openings. The saved TSDF preview preserved more openings and also omitted some labeled spoke pixels. In the controlled mesher comparison above, Advancing Front with visibility also left more openings when fed the same Dense input as Poisson. The visible spoke surface remains noisy in both the standard mesh and the TSDF preview. [Saved spoke depth diagnosis](01-rotation-flow-fusion.md#depth-errors-in-the-saved-application-reconstruction)

### Geometry-only review of the four local SSR projects

Kept the saved main meshes and job checkpoints. Filled the missing Advancing Front and TSDF previews, rim-fitted masks, COLMAP feature databases, and rim/spoke diagnostics. Flutter's artifact readers verified all four projects. The two 72-frame Poisson variants end geometry at `decimate` and the 36-frame OpenMVS project ends it at `mesh`. The original 72-frame project retains its historical `texture` checkpoint. No texture job ran.

For each missing TSDF preview, estimated depth from that project's own frames, masks, and poses with OpenMVS CPU and two geometric iterations. Applied RGB free-space rejection, PCL support, observed-corner TSDF (`voxel=0.005`, `truncation=0.06`), confidence re-estimation, mixed depth/RGB trim, and a minimum component area of `0.0004`. The 36-frame preview has 1,112,490 faces. The Rim geometry Dense analysis used the original run's rim band (`r=0.835–0.900`, `z=0.080–0.175`, holdouts `[30,80)`, `[270,320)`) after its automatic crop produced a folded spline.

Reprojected the three 72-frame TSDF previews on the same six labeled input views used above. Refined poses covered 43 of 3,907 opening pixels and 8,122 of 8,179 spoke pixels. Rim geometry covered 110 openings and 8,136 spoke pixels. The original TSDF covered 95 and 7,997, respectively. These are in-sample coverage checks of the saved previews, not depth accuracy or a controlled isolation of pose or mask changes.

### Pipeline geometry versus TSDF on excluded views

**2026-12-05.** Compared the current app's stock geometry branch (fusion weight 4, Poisson depth 10, SurfaceTrimmer 4, and decimator at 0.1) with the complete RGB/PCL/TSDF branch. Reused the frozen depth workspaces and previously built TSDF surfaces for sectors `[30°, 80°)` and `[300°, 350°)`, and ran both branches from scratch with a new `[100°, 150°)` holdout. The new sector excludes frames 22–30 from OpenMVS, stereo neighbors, RGB background estimation, and TSDF. Marked patches of metal and confirmed openings in frames 23, 25, and 28 from the original RGB before inspecting the meshes. The saved camera model is fixed across the variants. Checked the reference and stereo-neighbor IDs in all 63 raw, RGB-filtered, and recalibrated map headers against the training cameras. The two archived folds also passed that check. [New annotation polygons](../ssr-5-holdout-100-annotations.json)

| Excluded sector | Branch | Opening pixels blocked | Spoke pixels covered | Probes measured | Depth median / P90 |
| --- | --- | ---: | ---: | ---: | ---: |
| 30–80° | Pipeline mesh | 1,568 / 1,568 | 3,644 / 3,644 | 11 / 11 | 0.0418 / 0.0732 |
| 30–80° | TSDF | 130 / 1,568 | 3,607 / 3,644 | 11 / 11 | 0.0077 / 0.0355 |
| 100–150° | Pipeline mesh | 3,686 / 3,686 | 3,498 / 3,498 | 11 / 11 | 0.0733 / 0.3690 |
| 100–150° | RGB-filtered maps, same Poisson pipeline | 3,686 / 3,686 | 3,498 / 3,498 | 11 / 11 | 0.0746 / 0.3765 |
| 100–150° | TSDF | 415 / 3,686 | 3,426 / 3,498 | 11 / 11 | 0.0236 / 0.0321 |
| 300–350° | Pipeline mesh | 2,339 / 2,339 | 4,535 / 4,535 | 25 / 25 | 0.0394 / 0.0590 |
| 300–350° | TSDF | 100 / 2,339 | 4,428 / 4,535 | 25 / 25 | 0.0166 / 0.0510 |

All scores above use the same 640 × 360 calibration and frontmost camera-Z raster. Metrics are paired on visible probes whose two endpoints were both excluded. This scorer uses integer pixel centers with the same `load_cameras` intrinsics for the labeled polygons and track sampling, rather than the earlier separate probe offset. The new holdout measures 11 tracks from frame 23 to frame 28. The high stock P90 there includes two spoke probes with hits about 0.37 scene units in front of their reference. Those probes were also matched by TSDF with errors below 0.01. The depth reference uses the same footage and calibration, not an independent millimeter measurement.

The RGB-only control rejected 668,530 depth samples and still covered all labeled openings after Poisson. The tested TSDF branch kept most windows open and lowered paired depth error in all three sectors. It left 72 labeled spoke pixels uncovered in the new sector and still blocked 319 opening pixels in frame 28 alone. The full combination changes more than one step, so this A/B does not isolate TSDF from PCL or from the later trim. Keep the production mesh unchanged while checking how to recover missing spoke support. [Per-frame scores](../experiments/mesh-holdout/results.json)

**TSDF stage audit on the new holdout.** Before trimming, TSDF left only 7 labeled metal pixels uncovered and blocked 611 opening pixels. The mixed trim raised the missing-metal count to 56 and lowered blocked windows to 465. The component cut moved the counts to 72 and 415. Paired spoke depth stayed unchanged across those three stages. Thus 65 of the 72 missing labeled spoke pixels appeared after extraction. Eroding each RGB region with OpenCV's elliptical 2 px kernel still left 41 of 2,181 metal pixels uncovered and 227 of 2,211 opening pixels blocked on the final TSDF. The pipeline mesh covered every opening pixel even after erosion. Frame 28 contains 319 of the 415 remaining blocked opening pixels. Use these separate metal and opening samples as controls when testing a protection rule based on positive depth evidence from training views only.

**Independent replay of the new holdout.** Both Poisson variants again blocked all 3,686 opening pixels. The TSDF branch blocked 454 of 3,686, covered 3,395 of 3,498 spoke pixels and kept P90 at 0.0321. The stock Poisson P90 moved from 0.3690 to 0.0773. None of the 63 raw depth-file hashes matched between the two independent CPU depth runs, while each fusion kept its own frozen hashes unchanged. In the replay, 17 of 103 missing spoke pixels were already absent after extraction, 76 more were lost at the mixed trim, and 10 more at the component cut. The opening and depth advantages repeated. The large stock P90 on the first run should not be treated as a stable effect size.

Reproduce the new fold with the app's tool directory and PCL helpers built in `build/pcl_depth_edges`. The run directory must be new. The stock and RGB-only Poisson branches verify that fusion leaves their respective depth maps byte-for-byte unchanged.

```sh
suite=.scratch/turntable-dense-accuracy
experiment="$suite/experiments/mesh-holdout"
cmake -S CPP/PclDepthEdges -B build/pcl_depth_edges -DCMAKE_BUILD_TYPE=Release
cmake --build build/pcl_depth_edges
bash "$experiment/reconstruct.sh" "$project_dir" "$run_dir" "$tools_bin" 100 50
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/score_mesh.py" \
  "$project_dir" "$run_dir/raw/split.json" "$suite/ssr-5-holdout-100-annotations.json" \
  "$suite/ssr-5-spoke-tracks.json" "$run_dir/stock/model_surface_decimated.ply" \
  "$run_dir/tsdf.ply" --rgb-poisson "$run_dir/rgb-poisson/model_surface_decimated.ply" --include-tsdf-stages
PYTHONPATH=python python3 -m unittest discover -s "$experiment"
```

### Positive depth evidence as a veto on trimming

Kept the observed-corner meshes, RGB and confidence maps, camera poses, and component cutoff frozen. Regenerated the mixed trim on three angular folds and the independent repeat of the 100–150° fold. All four regenerated baseline PLYs matched their archived outputs byte-for-byte. No evaluation frame contributed depth or RGB votes.

For each face that would be cut by depth or mixed evidence, projected its corners, edge midpoints, and centroid. Positive evidence required every sample to agree in camera-Z with a pixel that survived PCL corroboration, in at least two nonadjacent 30° sectors. The guard does not override separated RGB-only contradictions. Compared tolerances 0.02 and 0.04 scene units and a 0.04 variant requiring strictly more positive than negative sectors. The TSDF lattice spacing is 0.005 and the truncation band is 0.06. All variants keep the same 0.0004 minimum component area.

| Fold | 0.02 metal / opening gained | 0.04 metal / opening gained | 0.04 with sector majority metal / opening gained |
| --- | ---: | ---: | ---: |
| 30–80° | 14 / 48 | 23 / 140 | 20 / 15 |
| 100–150°, first | 20 / 25 | 35 / 46 | 22 / 22 |
| 100–150°, repeat | 33 / 10 | 62 / 22 | 42 / 9 |
| 300–350° | 24 / 18 | 32 / 30 | 12 / 2 |

Values are newly covered labeled pixels relative to the original cleanup. More metal coverage is useful. More opening coverage is a regression. No variant worsened coverage by losing pixels already occupied by the baseline. The majority rule kept paired spoke P90 unchanged in every fold, but reblocked some openings in all four runs. The loose 0.04 guard increased P90 in both archived sectors. Keep the existing cleanup. Positive PCL evidence is derived from the same depth maps that supplied TSDF, so it is not an independent check of object identity. The opening metric counts any ray intersection. It does not yet distinguish a real deeper surface from a bridge at spoke depth. [Results](../experiments/mesh-holdout/protected-trim-results.json)

Reproduce the candidate surfaces after the previous holdout recipe. To score them, use `score_mesh.score` with the holdout split, its annotation polygons and the shared spoke tracks. Compare occupied pixels before and after for each class.

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/protect_trim.py" \
  "$project_dir" "$run_dir/rgb" "$run_dir/calibrated" "$run_dir/pcl.ply" \
  "$run_dir/pcl.json" "$run_dir/observed.ply" build/pcl_depth_edges/pcl_depth_edges \
  "$new_output_dir"
```

### Can COLMAP tracks provide a separate depth cue?

The stock `ssr-5/temp/dense/sparse/points3D.bin` contains a zero point count. Dense imports that camera-only workspace, while `temp/colmap_features/sparse` already holds 4,897 triangulated points and 19,635 observations at fixed turntable poses. SQLite retains 2D keypoints and pairwise matches. Triangulated XYZ and per-image observation indices belong to the sparse model. For the pinhole OpenMVS build used here, `SelectViews` populates the sparse depth initialization list through `SelectNeighborViews` only when the reference image has no neighbor list. The current turntable pipeline supplies explicit neighbors. Importing points is therefore not equivalent to using them as depth seeds in this configuration. Keep the stereo neighbor lists fixed for the first experiment. [COLMAP database](https://colmap.github.io/database.html) · [Sparse model format](https://colmap.github.io/format.html#sparse-reconstruction) · [Installed OpenMVS revision](https://github.com/cdcseacave/openMVS/blob/8dad1e7/libs/MVS/SceneDensify.cpp#L298-L305)

In the full 72-view sparse model, 2,569 points have at least three observations and reported mean reprojection error at most 1.5 px on the input grid. A direct observation audit across the nine labeled frames counted 182 sparse observations in the spoke polygons (99 after that filter) and none in the labeled openings. In frames 23, 25 and 28 none of the observed features landed inside the labeled spoke patches. The audit used the observed keypoint pixels scaled to the 640 × 360 label grid and is not a holdout score or a claim about projected 3D coverage. An unobserved keypoint is not evidence of empty space.

Start with a read-only coverage audit of the metal pixels lost at trim and remaining blocked opening rays. Per fold, re-triangulate using only training-to-training matches and the same fixed cameras. Dropping held-out track observations from a full-model export is not sufficient because the XYZ values already used those observations. Test whether reliable tracks (broad triangulation angle, small reprojection error and stable depth) agree with the first visible mesh layer near the actual observations. Only if support reaches the target areas, try preserving already existing pre-trim faces where that depth corroborates them, with the strong RGB veto intact. Keep the depth maps and all other settings frozen, and measure paired depth, recovered spokes, and newly blocked openings. Do not insert lone sparse points into TSDF or spread their depth across unobserved faces.

### Train-only sparse support on lost spoke rays

Rebuilt tracks and triangulated XYZ independently for each angular split from the masked COLMAP database's verified training-to-training correspondences, with fixed saved poses and no held-out observations. The two 100–150° runs share the same sparse tracks but have different frozen Dense reconstructions. Verified the pinhole intrinsics, pixel centers, and pose against the Dense workspace. A qualified track has at least three observations, at least 5° of triangulation angle between its rays, and mean reprojection error at most 1.5 px at 1280 × 720.

The main audit required a projected track within 1.5 px and 0.02 scene units of the frontmost mesh depth at 640 × 360. Lost spokes count only labeled pixels covered before cleanup but absent in the baseline output. Reblocked openings are newly covered pixels from the PCL-majority guard above. The qualifying tracks are evidence from a different estimator using the same video. This audit does not establish whether an opening hit is an incorrect bridge or a real deeper surface.

| Sector | Qualified tracks | Lost spoke pixels supported | Retained spoke pixels supported | Reblocked opening pixels supported |
| --- | ---: | ---: | ---: | ---: |
| 30–80° | 1,679 | 0 / 26 | 714 / 3,607 | 3 / 15 |
| 100–150°, first | 2,033 | 0 / 65 | 8 / 3,426 | 5 / 22 |
| 100–150°, repeat | 2,033 | 2 / 86 | 4 / 3,395 | 1 / 9 |
| 300–350° | 1,832 | 0 / 94 | 723 / 4,428 | 0 / 2 |

The wider 3 px and 0.04-unit gate supported 11 lost spoke pixels in the 100–150° repeat and none in the other three runs. Including all triangulated tracks at that gate did not recover additional lost-spoke support. The wide qualified gate also agreed with 19 newly blocked opening pixels. Do not implement the planned protection rule on this evidence. The sparse tracks find plenty of already reconstructed texture in two sectors but almost no depth-confirmed anchors at the places we need to recover. [Audit metrics](../experiments/mesh-holdout/sparse-support-results.json)

Use the previously documented reconstruction and guard experiment to produce the frozen mesh inputs, then run the audit for each split.

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/sparse_support.py" \
  "$project_dir" "$run_dir/raw/split.json" "$suite/ssr-5-holdout-100-annotations.json" \
  "$run_dir/observed.ply" "$guard_run/baseline.ply" "$guard_run/pcl-004-majority.ply"
PYTHONPATH=python python3 -m unittest discover -s "$experiment"
```

### Frame 28 first-hit opening layers

Reprojected the observed-corner, trimmed, and cleaned TSDF stages of the two 100–150° runs into held-out frame 28. Measured the first intersection on each annotated ray and unprojected camera-Z into the saved wheel coordinates. The existing axial band `z=0.02–0.23` is a comparison range for the face, not a surface label. The manually annotated RGB openings are the evaluation reference.

| Run | Opening patch | Visible mesh hits | Hits in the spoke-height band | Hits behind the band | Hits from the largest component alone |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original | 1 | 300 | 300 | 0 | 293 |
| Original | 2 | 12 | 2 | 10 | 0 |
| Original | 3 | 7 | 7 | 0 | 7 |
| Repeat | 1 | 319 | 319 | 0 | 319 |
| Repeat | 2 | 30 | 0 | 30 | 0 |
| Repeat | 3 | 37 | 37 | 0 | 0 |

Patch 1 is the dominant obstruction in both rounds. Its axial median is 0.143 / 0.150 and radial P10–P90 is 0.353–0.430 / 0.349–0.427, far inside the fitted outer flange band at 0.835–0.900. The held-out RGB shows background there. The combination supports a false near-face bridge rather than an apparent occlusion from the outer flange. Keeping only the largest edge-connected mesh would leave the dominant bridge. Patch 2 has separate, deeper fragments. The axial position alone does not establish their identity as rear metal or background.

The same patch already had 335 and 329 first hits at spoke height in the pre-trim TSDF. Reprojecting the final hits into training views gives the following counts. PCL agreement requires depth within 0.02 scene units. Every column independently requires evidence in two nonadjacent 30° sectors. The free-space audit projects only the first hit, whereas the mesh trim needs evidence for all seven samples on a face, so the counts are not predicted cuts.

| Run | Patch 1 hits | PCL depth agrees | RGB free space | Depth free space | Mixed free space | Both PCL and mixed free space |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Original | 300 | 208 | 5 | 20 | 92 | 38 |
| Repeat | 319 | 236 | 7 | 20 | 101 | 56 |

Most of the front bridge already has PCL depth support, while RGB alone contradicts very little of it. Mixed free space also flags 285 of 1,527 and 359 of 1,501 occupied labeled spoke pixels under the same per-ray rule, so there is no basis to replace the face test with an unconditional ray cut. Trace the actual training pixels and read their RGB motion before changing cleanup. The identity of the deeper fragments and the photometric cause of the front bridge remain unverified. [Audit report](../experiments/mesh-holdout/opening-rays-results.json)

Reproduce after the documented 100–150° reconstruction. The optional NPZ contains the first-hit pixels, wheel XYZ, and the PCL and mixed vote outcomes for plotting. To check the largest component, filter the existing TSDF with `turntable_mesh_components.py --largest` and rasterize the result on the same frame and polygons.

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/opening_rays.py" \
  "$project_dir" "$run_dir" "$suite/ssr-5-holdout-100-annotations.json" \
  build/pcl_depth_edges/pcl_depth_edges --rays "$run_dir/frame-28-rays.npz"
```

### Training RGB motion behind the frame 28 bridge

Traced the 300 and 319 first-hit rays from opening patch 1 back to concrete PCL-confirmed depth pixels. A source camera contributes when camera-Z agrees to 0.02 scene units. Deduplicated the source pixels within each frame and unprojected their measured depth before predicting their motion. The controls are points from the labeled metal of frame 28 in the same radial and axial band (`r=0.33–0.45`, `z=0.02–0.23`). Used only training images to measure motion. No path jumps across the withheld sector.

Followed the selected source pixels with OpenCV pyramidal Lucas–Kanade over two or three adjacent steps in each direction. Each step required forward/backward cycle error at most 0.75 px and forward photometric patch error at most 12. Classified a reliable endpoint only when the fixed-camera and turntable predictions were separated by at least 4 px. To match one hypothesis, the endpoint had to be within 1.5 px of it and at least 3 px from the other. A reliable endpoint at least 3 px from both is classified as other motion. Low texture, untrackable and ambiguous points stay unresolved.

| Run, three steps | Region | Unique source pixels per frame, summed | Static-like | Rotation-like | Other motion | Unresolved |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Original | Bridge | 2,327 | 3 | 402 | 670 | 3,326 |
| Original | Spoke control | 5,503 | 23 | 1,356 | 683 | 7,987 |
| Repeat | Bridge | 2,402 | 11 | 604 | 626 | 3,333 |
| Repeat | Spoke control | 4,371 | 25 | 1,038 | 645 | 6,379 |

These are dependent path counts from the same footage. Three-step bridge paths are rarely static-like. The two-step check also favored rotating or other motion, with 11 and 30 static-like paths. Of the 670 and 626 other-motion bridge paths at three steps, 615 and 548 end more than 1 px from the epipolar line of the source pixel. For the 55 and 78 paths that stay within 1 px, the alternative triangulated depth differs from the input by more than 0.02 scene units. This measures consistency under the saved cameras. It does not identify reflections unambiguously.

A source-pixel overlay for frames 42, 43 and 47 shows many bridge seeds riding the edge between the glossy spoke and the opening. The combination supports testing mixed edge support rather than a fixed-background-only failure. The photometric path can also follow nearby metal even when the sampled depth pixel lies just off it. Before changing TSDF cleanup, test a boundary guard at the input that separates the two sides of an internal opening, and measure how much actual spoke edge it removes. The reconstruction and production thresholds were unchanged. [Metrics and sensitivity check](../experiments/mesh-holdout/training-motion-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/training_motion.py" \
  "$project_dir" "$run_dir" "$run_dir/frame-28-rays.npz" --steps 3
PYTHONPATH=python python3 -m unittest discover -s "$experiment"
```

### RGB edge guard versus matched thinning

Kept the two frozen 100–150° runs, calibrated depth maps, training cameras, voxel grid, cleanup and component cutoff unchanged. Started from the same PCL-confirmed training depths and suppressed selected votes before TSDF. A replay with no suppressed votes produced identical observed, trimmed and final PLY bytes. The fixed geometric face band was `r=0.33–0.65`, `z=0.02–0.23`. No held-out annotations were used in any filter.

- **Directional guard.** Allow the test in a one-pixel band around OpenCV Canny edges. Compare the seed with 24 local samples in Lab and depth. Require three similar-color neighbors with farther depth or confirmed background, at most one similar-color neighbor agreeing with the seed depth, and at least two different-color neighbors agreeing with it. This is a color-side proxy, not a measured physical contour.
- **Full edge-strip removal.** Suppress all depth votes in that one-pixel band in the face area.
- **Matched random controls.** For each variant and training image, suppress the same number of votes from the same geometric face band without conditioning on image edges.

The directional guard suppressed 1,454 and 1,357 votes, about 0.3% of PCL seeds in the band. The edge strip suppressed 259,610 and 258,163, about 51%. Evaluated the same held-out opening and spoke polygons and ten additional narrow metal-side polygons (1,905 pixels at 640 × 360) drawn from the held-out RGB before inspecting the candidates. For edge preservation, compare both coverage and first-hit depth with the baseline. A pixel marked as metal supplies a coverage label, not a measured ground-truth depth. [Edge labels](../ssr-5-holdout-100-edge-labels.json)

| Run | Variant | Opening pixels blocked | Metal-edge pixels hit | Spoke probes | Paired baseline → candidate depth P90 |
| --- | --- | ---: | ---: | ---: | ---: |
| Original | Baseline | 415 | 1,409 | 11 | 0.0321 → 0.0321 |
| Original | Directional | 412 | 1,410 | 11 | 0.0321 → 0.0321 |
| Original | Directional-matched random | 415 | 1,409 | 11 | 0.0321 → 0.0321 |
| Original | Edge strip | 381 | 1,304 | 9 | 0.0292 → 0.1637 |
| Original | Strip-matched random | 371 | 1,249 | 11 | 0.0321 → 0.0332 |
| Repeat | Baseline | 454 | 1,404 | 11 | 0.0321 → 0.0321 |
| Repeat | Directional | 454 | 1,404 | 11 | 0.0321 → 0.0321 |
| Repeat | Directional-matched random | 454 | 1,404 | 11 | 0.0321 → 0.0321 |
| Repeat | Edge strip | 419 | 1,342 | 11 | 0.0321 → 0.1109 |
| Repeat | Strip-matched random | 387 | 1,298 | 11 | 0.0321 → 0.0336 |

The directional guard hardly changed the result. The strip removed some opening hits, but less than its random control in both runs. It also systematically hurt metal-edge coverage and visible spoke depth. Of the 1,409 and 1,404 baseline edge hits, only 1,088 and 1,081 remained within 0.02 scene units of their original depth after strip removal. The random strip control is an ablation, not a proposed filter. Do not adopt these guards. Test one-sided comparison during depth validation rather than removing points by proximity to edges. [Scores and first-hit changes](../experiments/mesh-holdout/edge-support-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/edge_support.py" \
  "$project_dir" "$run_dir" "$candidate_dir" build/pcl_depth_edges/pcl_depth_edges \
  directional directional-random strip strip-random
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/score_edges.py" \
  "$project_dir" "$run_dir/raw/split.json" "$suite/ssr-5-holdout-100-annotations.json" \
  "$suite/ssr-5-spoke-tracks.json" "$suite/ssr-5-holdout-100-edge-labels.json" "$raster_dir" \
  "baseline=$run_dir/tsdf.ply" "directional=$candidate_dir/directional/tsdf.ply" \
  "directional-random=$candidate_dir/directional-random/tsdf.ply" \
  "strip=$candidate_dir/strip/tsdf.ply" "strip-random=$candidate_dir/strip-random/tsdf.ply"
```

### One-sided RGB windows for ranking frozen depth hypotheses

For the first and repeat 100–150° runs, located the exact PCL-confirmed depth pixels supporting the bridge and radial/axial-matched spoke controls. Kept cameras, depths and OpenMVS normals frozen. This is a diagnostic on existing candidates, not a new OpenMVS run. The 9 × 9 source patch is warped into the target using the local plane from the packed depth-map normal. Compared the saved depth and counter-hypotheses at ±0.06 scene units using uniform zero-mean NCC. Excluded pairs with a closer observed target depth that could occlude the tested point.

The one-sided mask stays in the four-connected region of the center pixel without crossing Canny edges in the source or any of the three warped target patches. All depth hypotheses use the same mask. A center on a contour, fewer than 24 retained samples, or insufficient texture leaves the masked score unavailable. The count-matched control uses the same number of pixels closest to the patch center without conditioning their placement on edges. All reported comparisons use the same source pixels with at least two target pairs scored by all three methods.

Compared the actual neighbor IDs stored by OpenMVS with an exploratory 30–60° set outside those neighbor lists. Both use training photos only. The wider pairs still share source imagery and overlap the angles used by PCL for corroboration. AUC here is a ranking score on the chosen bridge and spoke samples, with 0.5 indicating no ranking advantage.

| Target pairs | Run | Common bridge / spoke pixels | NCC AUC, full / count-matched / one-sided | Depth-margin AUC, full / count-matched / one-sided |
| --- | --- | ---: | --- | --- |
| OpenMVS neighbors | Original | 712 / 3,023 | 0.712 / 0.666 / 0.620 | 0.388 / 0.411 / 0.544 |
| OpenMVS neighbors | Repeat | 670 / 2,341 | 0.689 / 0.649 / 0.560 | 0.371 / 0.410 / 0.454 |
| 30–60° non-neighbors | Original | 235 / 1,830 | 0.749 / 0.745 / 0.783 | 0.503 / 0.541 / 0.605 |
| 30–60° non-neighbors | Repeat | 206 / 1,452 | 0.798 / 0.802 / 0.821 | 0.533 / 0.552 / 0.654 |

The depth margin is saved-depth NCC minus the better shifted-depth NCC. On native neighbors, the one-sided window made its raw NCC less discriminative. On 30–60° pairs, it improved both rankings in both runs, but only 235 of 2,327 and 206 of 2,402 bridge source pixels supplied a matched comparison. A margin threshold set to retain about 95% of eligible spokes in the original run retained 1,354 of 1,452 eligible repeat spoke pixels (93.3%). It rejected 43 of 206 eligible repeat bridge pixels, only 1.8% of all repeat bridge source pixels. These are input pixels from one recording, not counts of cleared mesh rays. The cross-run check still reuses the same held-out region and photos. Keep the signal experimental and test coverage on a different sector before promoting it. [Full scores and threshold-transfer check](../experiments/mesh-holdout/one-sided-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/one_sided_patch.py" \
  "$project_dir" "$run_dir" "$run_dir/frame-28-rays.npz" \
  --pairs angular --sample-scores "$run_dir/one-sided-scores.npz"
PYTHONPATH=python python3 -m unittest discover -s "$experiment"
```

Use `--pairs native` to score the OpenMVS neighbor lists. For threshold transfer, take the original run's 5th percentile of the spoke margin and count scores below it in the repeat arrays. Array axes in the NPZ are source pixels, window modes, and score features.

### Cross-sector transfer of one-sided patch scores

Reused the frozen RGB-filtered DMaps, PCL-confirmed inputs and TSDF surfaces for `[30°, 80°)` and `[300°, 350°)`. Sampled the first hit in every labeled opening and spoke polygon on the three evaluation frames in each fold, then projected those XYZ points back to actual PCL-confirmed training samples. Deduplicated source pixels within each frame. Neither evaluation sector contributed frames to its own depth maps or patch comparisons. Scored only 30–60° training pairs that were not native stereo neighbors. The first 100–150° run supplied all thresholds, with no tuning on these two folds. Unscored source pixels do not count as rejected.

| Evaluation sector | Radial band | Bridge source pixels scored / all | One-sided margin rejected bridge / all | One-sided margin rejected metal / scored |
| --- | --- | ---: | ---: | ---: |
| 30–80° | 0.33–0.45 | 69 / 333 | 6 / 333 | 188 / 1,889 |
| 300–350° | 0.33–0.45 | 1 / 17 | 0 / 17 | 165 / 1,700 |
| 30–80° | 0.33–0.65 | 103 / 507 | 9 / 507 | 310 / 2,562 |
| 300–350° | 0.33–0.65 | 28 / 121 | 14 / 121 | 567 / 3,276 |

In the broader, previously used spoke band, one-sided **NCC** ranked the annotated samples better than the full window in both folds (AUC 0.657 → 0.722 and 0.673 → 0.728). The one-sided **depth margin** improved in 30–80° (0.537 → 0.617) and did not improve in 300–350° (0.730 → 0.721). The narrower 300–350° test has only one scored bridge source pixel and cannot support a ranking claim. In the broader band, the fixed margin rejected 12.1% and 17.3% of the scored metal controls instead of the roughly 5% used to calibrate it. These are patch rankings and source-pixel classifications on one SSR video, not a change measured on the mesh. Do not promote the patch score to a rejection filter. [Coverage, rankings and transfer counts](../experiments/mesh-holdout/cross-sector-patch-results.json)

Reproduce by arranging the relevant frozen `rgb/`, `pcl.ply`, and `pcl.json` in a run directory and passing that fold's cleaned TSDF and annotation file. Also run with the default radial band for the narrow comparison.

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/cross_sector_patch.py" \
  "$project_dir" "$run_dir" "$cleaned_tsdf" "$sector_annotations" \
  "$experiment/one-sided-results.json" "$new_output_dir" --radius .33 .65
PYTHONPATH=python python3 -m unittest discover -s "$experiment"
```

### Fivefold symmetry as negative opening evidence

Tested existing TSDF first-hit rays in the spoke band `r=0.33–0.65`, `z=0.02–0.23`. Kept the axis, poses, RGB evidence, PCL depths, and meshes fixed. Rotated each XYZ by 0°, 72°, 144°, 216°, and 288° about the saved wheel axis, preserving height. The 100–150° runs use frame 28's dominant opening and its labeled spoke controls. The 30–80° and 300–350° runs use all their labeled opening and spoke polygons. Evidence is computed only from each fold's training cameras. No surface was added or removed.

A copy has background evidence when an eroded RGB-confirmed background patch covers it in two nonadjacent 30° camera sectors. A copy has surface evidence when its camera depth agrees with a PCL-confirmed depth to 0.02 scene units in two nonadjacent sectors. The strict symmetry rule needs two different physical copies with distinct, nonoverlapping pairs of camera sectors. Separated surface evidence at any equivalent copy makes a background decision a conflict. A ray with neither signal remains unknown. PCL agreement is not a material label, and the folds share the same recording. A 36° half-pitch shift tests whether the result depends on rotating to the right part of the fivefold pattern.

| Run | Bridge rays in band | Direct clear | Any-copy clear | Strict clear / conflict / surface / unknown | New strict clear | Strict clears on spoke controls |
| --- | ---: | ---: | ---: | --- | ---: | ---: |
| 30–80° | 130 | 0 | 1 | 0 / 0 / 87 / 43 | 0 | 0 / 3,346 |
| 100–150°, first | 300 | 5 | 15 | 1 / 12 / 202 / 85 | 1 | 0 / 1,456 |
| 100–150°, repeat | 319 | 6 | 12 | 3 / 1 / 261 / 54 | 3 | 0 / 1,404 |
| 300–350° | 83 | 0 | 0 | 0 / 0 / 51 / 32 | 0 | 0 / 4,297 |

The 36° offset falsely yielded strict clears on 252, 88, 69, and 495 labeled spoke rays, respectively. Correct 72° copies preserve the material pattern in these sampled areas, but the strong rule finds only four additional uncontested first hits in annotated windows across the four runs. Many false surfaces instead acquire corroborating PCL depths. Do not promote symmetry to a carving rule with the current RGB masks. Check the upper bound using more complete manually labeled background in some training frames while continuing to exclude the held-out RGB. [Per-run evidence and controls](../experiments/mesh-holdout/symmetry-opening-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/symmetry_openings.py" \
  "$project_dir" "$run_dir" "$evaluation_rays_npz"
PYTHONPATH=python python3 -m unittest discover -s "$experiment"
```

Use `opening_rays.py` for the frame-28 evaluation rays or the NPZ exported by the cross-sector score for the archived folds. The run directory must supply the matching `rgb/`, `pcl.ply`, and `pcl.json`.

### What the existing masks already know about openings

No new labels were drawn. Scored BRIA's native binary masks, the OpenMVS ignore mask, and geometry-clipped BRIA masks using the existing annotated frames. The geometry envelope was refit inside each training split and applied only as a mask intersection. Camera poses, RGB evidence and all depth maps remained frozen. At 640 × 360 a BRIA or rim pixel counts as background only if its native area is entirely clear. The OpenMVS mask uses the experiment's nearest-neighbor ignore grid.

| Held-out sector | Opening pixels in existing labels | BRIA background | OpenMVS background | Rim-fit background |
| --- | ---: | ---: | ---: | ---: |
| 30–80° | 1,568 | 1,389 | 1,389 | 1,389 |
| 100–150° | 3,686 | 3,290 | 3,290 | 3,290 |
| 300–350° | 2,339 | 1,779 | 1,793 | 1,779 |

None of these masks label any of the 11,677 marked spoke-interior pixels as background. On the 100–150° sector, none labels any of the 1,905 already marked edges as background. On frame 28 all three masks mark all 1,689 labeled opening pixels as clear. Mask performance outside those annotated patches is unknown. The rim intersection does not add information about the internal windows on these samples.

Substituted the training mask's background for RGB-texture confirmation in the same symmetric, per-ray diagnostic. Kept the 3 × 3 erosion and the disjoint-sector/PCL criteria. The baseline RGB score matched the previous audit exactly. Without the additional RGB texture requirement, the same strict rule found 213 uncontested opening hits with BRIA compared with 4 in the RGB baseline across the four runs. In the two frame-28 runs BRIA found 86 and 57 uncontested hits, while 211 and 257 hits still had conflicting PCL surface support. Direct BRIA without equivalent copies found 90 and 75 uncontested hits, so most of this gain comes from the mask cue, not the symmetry rule. Strict BRIA did not mark any sampled metal ray as clear, while strict OpenMVS masks marked one such ray in the repeat. These are candidate classifications, not measurements on an edited mesh.

This does not require hand-labeling more frames. The practical next experiment is to add cross-view mask votes while preserving RGB and PCL evidence separately, and evaluate the effect on openings and the narrow metal edges. Do not treat a reference image's segmentation as proof of empty space in every other view. [Mask coverage and vote counts](../experiments/mesh-holdout/mask-evidence-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/mask_evidence.py" \
  "$project_dir" "$run_dir" "$evaluation_rays_npz" "$sector_annotations"
# For the 100–150° run, also pass --edge-labels "$suite/ssr-5-holdout-100-edge-labels.json".
```

### Adding direct BRIA votes to the frozen TSDF trim

Replayed the existing mixed RGB/depth trim on three angular holdouts and the independent depth replay of 100–150°. In each run the reconstructed baseline matched the archived final mesh byte for byte. Kept the TSDF input mesh, poses, original RGB-filtered and calibrated depth maps, and component area cutoff of 0.0004 fixed. Added a BRIA-only rejection when all seven triangle samples fell in the eroded BRIA background in two nonadjacent 30° sectors. Reused the same 3 × 3 erosion and training grid as for the RGB background. RGB uses masks as seeds, so RGB and BRIA from the same sector are not independent votes. BRIA was not mixed with individual RGB or depth votes to form a new pair. For the second variant, kept newly rejected triangles when all seven samples agreed with PCL-confirmed depth to 0.02 scene units in two nonadjacent sectors. No symmetry or new manual annotations were used.

| Held-out sector | Blocked opening pixels, baseline / BRIA / BRIA with PCL veto | Covered spoke interiors, same order | Baseline edge hits preserved within 0.02, same order | New BRIA candidate faces / with PCL conflict |
| --- | ---: | ---: | ---: | ---: |
| 30–80° | 130 / 1 / 45 | 3,607 / 3,607 / 3,607 | — | 230,527 / 48,621 |
| 100–150°, first | 415 / 83 / 203 | 3,426 / 3,416 / 3,416 | 1,409 / 773 / 848 | 225,132 / 43,667 |
| 100–150°, repeat | 454 / 106 / 230 | 3,395 / 3,384 / 3,384 | 1,404 / 748 / 854 | 231,621 / 42,095 |
| 300–350° | 100 / 24 / 24 | 4,428 / 4,405 / 4,406 | — | 245,028 / 46,658 |

The unprotected cut opened 80% and 77% of the pixels previously blocked in the two 100–150° runs. It also removed or shifted the frontmost surface on 45% and 47% of the baseline edge hits. PCL protection reduced that edge loss to 40% and 39% and left more opening pixels blocked. All paired depth probes survived with unchanged P90 (11 in each of the first three runs and 25 in the last), so those sparse probes and the spoke-interior coverage alone would have missed the edge damage. Only the 100–150° fold has narrow edge labels, and its two depth runs share the same photos and labels. Keep the current trim. Trace the votes against real edges back to the original training images and mask boundaries before testing a new rejection rule. [Per-frame coverage, edge depths and face counts](../experiments/mesh-holdout/mask-trim-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/mask_trim.py" \
  "$project_dir" "$run_dir/rgb" "$run_dir/calibrated" "$run_dir/pcl.ply" \
  "$run_dir/pcl.json" "$run_dir/observed.ply" "$run_dir/tsdf.ply" \
  build/pcl_depth_edges/pcl_depth_edges "$sector_annotations" \
  "$suite/ssr-5-spoke-tracks.json" "$new_output_dir"
# For the 100–150° runs, add --edge-labels "$suite/ssr-5-holdout-100-edge-labels.json".
```

### Tracing BRIA votes on the metal edges

Re-rendered the first-hit triangles of the unchanged baseline meshes in the three labeled 100–150° views and verified the original depth rasters exactly. Traced each triangle's three vertices, three midpoints and center through the 63 training cameras. The votes at zero additional shift match the original BRIA trim bit for bit. The CSV logs join each evaluation ray to the baseline face ID, and each voting training image to the limiting sample in both voting-grid and original mask coordinates. The evaluation images and masks do not contribute any votes.

Computed the minimum chessboard distance to foreground or outside the image across the seven samples. A vote survives an additional integer shift radius `r` if its original 3 × 3 free-space footprint stays clear for every displacement within `r` pixels along either axis. The table counts rays whose first triangle still has two nonadjacent 30° sectors with this margin. The grid is 640 × 360, so four grid pixels span eight pixels on the native 1280 × 720 masks. This is a sensitivity bound on the rounded sampling grid, not a measurement of camera error.

| Run | Held-out ray outcome after BRIA trim | Total rays | BRIA pair at shift radius 0 / 1 / 2 / 4 / 8 px |
| --- | --- | ---: | ---: |
| First | Opening cleared | 332 | 331 / 282 / 224 / 102 / 42 |
| First | Metal edge lost or shifted | 636 | 627 / 495 / 284 / 33 / 1 |
| Repeat | Opening cleared | 348 | 348 / 307 / 245 / 125 / 60 |
| Repeat | Metal edge lost or shifted | 656 | 640 / 493 / 282 / 37 / 5 |

Every damaged-edge ray with direct BRIA support had at least one separated pair whose two votes came from internal mask holes, classified by connectivity to the raster border. There may also be pairs involving the exterior background. Loss of isolated components or raster ties can account for some changes without a direct vote on the baseline first-hit face, so do not attribute all lost edges to that face's vote. Some edge rays also kept nearly the same depth even after removal of the original first triangle.

At a four-pixel margin about 5–6% of initially supported damaged-edge rays still had a separated pair, versus 31–36% of initially supported cleared-opening rays. At eight pixels only 1 and 5 damaged-edge rays still had support, and most useful rays lost support too. This measures vote sensitivity, but cannot tell whether a mask contour was misplaced, whether the pose or depth shifted the projection, or whether the silhouette changes due to occlusion. These counts are on the original first-hit faces, not results of re-trimming. A cautious next test is to run the same trim and component filter with a fixed extra margin, score the full re-render, and check transfer across angular folds without adopting a threshold from the two replays. [Per-frame counts and vote verification](../experiments/mesh-holdout/mask-vote-trace-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/mask_vote_trace.py" \
  "$project_dir" "$run_dir/rgb" "$mask_trim_output" \
  "$suite/ssr-5-holdout-100-annotations.json" "$suite/ssr-5-holdout-100-edge-labels.json" \
  "$new_output_dir"
```

### Whole-mesh A/B with a fixed BRIA margin

Started each variant from the archived mixed RGB/depth trim before component cleanup. Kept the underlying TSDF, camera poses, training masks and depth maps fixed. The new cut required two nonadjacent 30° sectors voting BRIA background at all seven triangle samples, as before. Tested extra margins of 0, 4 and 8 pixels on the 640 × 360 depth grid. These use square erosion kernels of 3, 11 and 19 pixels, respectively. No PCL veto was added to this experimental rule. Reapplied the 0.0004 component area cutoff and rendered every variant in its excluded views. The baseline and zero-margin variants reproduced their archived meshes byte for byte in all four runs. Across 36 consecutive variant comparisons on those views, the stricter cuts had nested coverage and no depth-order inversions.

| Held-out sector | Additional pixels opened, +0 / +4 / +8 | Previously blocked pixels | Edge hits at baseline depth ±0.02, +0 / +4 / +8 | Baseline edge hits |
| --- | ---: | ---: | ---: | ---: |
| 30–80° | 129 / 50 / 7 | 130 | — | — |
| 100–150°, first | 332 / 104 / 42 | 415 | 773 / 1,378 / 1,408 | 1,409 |
| 100–150°, repeat | 348 / 113 / 60 | 454 | 748 / 1,371 / 1,399 | 1,404 |
| 300–350° | 76 / 17 / 1 | 100 | — | — |

The four-pixel setting opened more rays than eight in every run, including both transfer sectors. It still lost or shifted 31 and 33 previously covered edge pixels in the two 100–150° runs, against 1 and 5 at eight pixels. Both added margins left a localized loss of 10 and 8 annotated spoke-interior pixels in frame 28, including three shared pixel coordinates. Neither margin reduced spoke-interior coverage in the other sectors. The same 11, 11, 11 and 25 paired depth probes were retained with unchanged P90 across variants. This does not test the true depth of the metal edge. Both 100–150° runs share photos and edge annotations, and the transfer sectors have only opening and spoke-interior annotations. Do not promote either margin as a default yet. Diagnose the residual frame-28 loss and verify narrow edges on another sector. [Per-frame scores and face counts](../experiments/mesh-holdout/mask-margin-trim-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/mask_margin_trim.py" \
  "$project_dir" "$run_dir/rgb" "$mask_trim_output" "$sector_annotations" \
  "$suite/ssr-5-spoke-tracks.json" "$new_output_dir"
# For the 100–150° runs, add --edge-labels "$suite/ssr-5-holdout-100-edge-labels.json".
```

### Locate the missing frame-28 spoke layer upstream of BRIA

Traced every hit counted as lost spoke-interior coverage after the +4/+8 BRIA cuts. The two margins produce the same 10 and 8 affected pixels in frame 28. In the unchanged clean baseline, their first hits were at camera depth 4.266–4.303 and axial wheel coordinate −0.672 to −0.616. Every hit was 1.069–1.207 scene units behind the median retained depth within four image pixels and inside the same labeled spoke polygon. The separation persists with 8- and 12-pixel neighborhoods. The original clean mesh had no near spoke-like intersection on any of these rays. Do not label the rear surface as a table, barrel, or reflection from depth alone.

| Where the near surface changed | First run | Repeat |
| --- | ---: | ---: |
| PCL triangles had a near first hit | 8/10 | 8/8 |
| TSDF before any trim had a near first hit | 10/10 | 8/8 |
| Mixed RGB/depth trim removed the near layer | 8/10 | 6/8 |
| Baseline component cleanup removed the remaining near hits | 2/10 | 2/8 |

Used the same held-out camera to render PCL, observed TSDF, mixed trim and the clean baseline. The observed TSDF first hits fall at camera depth 3.066–3.193. All 14 observed first faces that lost the near layer at mixed trim had separated **depth-only** support for rejection with zero RGB background votes. The other four had neither vote. At the shared affected pixel `(334, 224)` the first run used nominal sectors 0, 8 and 9; the repeat used sectors 3 and 7. A single sector blacklist would not explain the repeated failure. The new BRIA trim removes the *remaining* rear intersection on 8 and 6 rays. Its component pass removes the last small near intersections on the other two rays per run, which also failed the baseline area cutoff. This identifies which stage first loses the near intersection, not why stereo produced the depth disagreement. [Per-ray stage depths, vote bits and component areas](../experiments/mesh-holdout/mask-residual-trace-results.json)

Extended the score to count missing or shifted first hits in the existing wheel front band `z=0.02–0.23`. No +4 or +8 candidate removed or shifted a baseline front-band hit by more than 0.02 in the labeled spoke interiors across the four runs. This band is a diagnostic, not ground-truth metal: the near geometry on some traced rays lies just above its upper limit. At the narrow edges, +4 still removed or shifted 30 and 33 baseline front-band hits; +8 changed 1 and 5. Do not use interior coverage to choose a cut. The next useful test is to trace the training depths behind the false mixed-trim votes and check a narrowly targeted guard against opening regressions. Keep the current application trim unchanged.

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/mask_residual_trace.py" \
  "$project_dir" "$run_dir/rgb/split.json" "$mask_margin_output" \
  "$suite/ssr-5-holdout-100-annotations.json" --trace-frame frame_0028.png \
  --edge-labels "$suite/ssr-5-holdout-100-edge-labels.json" --pipeline-run "$run_dir" \
  --edge-helper build/pcl_depth_edges/pcl_depth_edges
```

### Depth-gap sensitivity and full mixed-trim replay

Replayed the exact seven-sample votes on the 14 frame-28 first-hit triangles previously removed from the near layer. Reproduced their archived RGB and depth sector bits. For each training view, logged signed measured depth relative to the triangle, the admitted coherent 3 × 3 free-space limit, and the BRIA class of the projected samples. The 8 first-run faces received 31 training-view votes and the 6 replay faces received 22. In all 53 votes the seven samples mapped to BRIA foreground. The median of the seven-sample minimum **central measured** depth gaps was 3.03% and 3.41% behind the surface. For mixed-trim opening controls with held-out first-hit depth 3.0–3.3, those medians were 5.46% and 5.31%. This shows a small-gap failure mode in the depth samples, not whether its underlying cause is reflection, calibration, or stereo correspondence.

| Group | First run retained removal support at 2 / 3 / 4 / 6 / 10% | Repeat retained removal support |
| --- | ---: | ---: |
| Incorrectly cut near-layer spoke rays | 8 / 2 / 1 / 0 / 0 | 6 / 4 / 0 / 0 / 0 |
| All opening rays cleared in the original mixed trim | 146 / 133 / 121 / 78 / 18 | 162 / 154 / 142 / 63 / 8 |
| Cleared opening rays with comparable held-out depth | 50 / 43 / 39 / 12 / 1 | 54 / 50 / 43 / 12 / 0 |

The thresholds use the **nearest patch depth**, not the central measurements used for the gap statistics. A coherent depth vote requires every sample to clear the tested ratio, with the original confidence rank and PCL edge acceptance unchanged. Opening counts include RGB-assisted decisions. No cleared opening ray in frame 28 matched both the held-out depth interval and zero RGB votes, so there is no fully matched local depth-only control. The table measures support for removing the original first triangle, not clearance of the whole ray. [Trace counts and per-view details for the spoke cases](../experiments/mesh-holdout/depth-vote-trace-results.json)

Ran full re-trims with 2%, 3%, and 4% depth gaps. Left RGB votes, poses, input depths, confidence admission, PCL edge guard and 0.0004 area cleanup fixed. All four 2% outputs reproduced the archived meshes byte for byte. For the larger gaps, rescaled each nonzero depth limit by `1.02 / (1 + gap)`. This replaces the existing 2% separation without admitting any previously rejected depth pixel.

| Held-out sector | Blocked opening pixels at 2 / 3 / 4% | Covered spoke interiors at 2 / 3 / 4% | Frame-28 near hits restored at 2 / 3 / 4% |
| --- | ---: | ---: | ---: |
| 30–80° | 130 / 150 / 197 | 3,607 / 3,630 / 3,631 | — |
| 100–150°, first | 415 / 440 / 461 | 3,426 / 3,471 / 3,480 | 0 / 6 / 7 of 8 |
| 100–150°, repeat | 454 / 457 / 477 | 3,395 / 3,451 / 3,474 | 0 / 2 / 6 of 6 |
| 300–350° | 100 / 109 / 128 | 4,428 / 4,474 / 4,492 | — |

Counted near-hit recovery within 0.02 scene units of the observed TSDF, not measured ground truth. The 4% variant recovered 13 of 14 focused near hits and reblocked 23–67 fully clear opening pixels per run. All depth probes survived. In 30–80°, both thresholds increased paired P90 from 0.0355 to 0.0471; in the two 100–150° runs P90 stayed unchanged. Neither global threshold meets the opening-preservation test. A next controlled comparison is to run conservative BRIA opening votes after the relaxed depth trim and measure whether the restored near hits survive. Do not change the application default. [Full-mesh results](../experiments/mesh-holdout/depth-gap-trim-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/depth_vote_trace.py" \
  "$project_dir" "$run_dir" "$sector_annotations" "$residual_trace_json" \
  build/pcl_depth_edges/pcl_depth_edges
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/depth_gap_trim.py" \
  "$project_dir" "$run_dir/rgb" "$run_dir/calibrated" "$run_dir/observed.ply" \
  "$run_dir/tsdf.ply" build/pcl_depth_edges/pcl_depth_edges "$sector_annotations" \
  "$suite/ssr-5-spoke-tracks.json" "$new_output_dir"
# For the 100–150° runs, add --edge-labels and --residual to score the labeled edges and traced patch.
```

### Combined cut in the application TSDF comparison

Applied a separate BRIA pair with an extra 4- or 8-pixel grid margin on top of the 3% and 4% depth-gap trims, before the same component filter. For the optional application profile, selected 4% with 4 extra mask pixels. It improves held-out opening and spoke-interior coverage in all four runs while preserving the improvement on the focused near layer. The stricter BRIA margin leaves more openings blocked in three runs. These cuts still trade off edge measurements and paired depth error, so they do not replace the primary reconstruction.

| Held-out sector | Blocked opening pixels, baseline → candidate | Covered spoke interiors, baseline → candidate | Paired spoke depth P90, baseline → candidate |
| --- | ---: | ---: | ---: |
| 30–80° | 130 → 123 | 3,607 → 3,631 | 0.0355 → 0.0471 |
| 100–150°, first | 415 → 368 | 3,426 → 3,480 | 0.0321 → 0.0321 |
| 100–150°, repeat | 454 → 377 | 3,395 → 3,474 | 0.0321 → 0.0321 |
| 300–350° | 100 → 97 | 4,428 → 4,492 | 0.0510 → 0.0526 |

The candidate recovered 7 of 8 and 6 of 6 traced near-layer rays. The number of sampled front-height edge hits decreased from 1,400 to 1,384 and 1,385 in the two 100–150° runs. The four runs come from one recording, and only the 100–150° group has narrow edge labels. [Full comparison and auxiliary profiles](../experiments/mesh-holdout/combined-trim-results.json)

**Application integration.** **TSDF → Build TSDF comparison** uses saved turntable inputs to estimate new CPU depth in an isolated workspace. The original maps in the `ssr-5` project have recalibrated confidence and cannot stand in for the raw workspace. The runner makes one observed TSDF for both profiles and publishes two meshes together using a generation manifest. It leaves the existing TSDF preview, the application's Dense files, Mesh and Texture alone. The generator made both previews from all 72 `ssr-5` frames on a workspace copy at 640 × 360. The production trim also matched the 100–150° first-run baseline and selected candidate PLY bytes using the same frozen inputs. The full-project pair is for visual comparison, not a new holdout score. [Application runner](../../../python/turntable_tsdf_preview.py)

### Transfer check with refined poses and rim masks on the same capture

No separate ready turntable recording of another wheel was available. Instead, tested the fixed application comparison profile without changing its parameters on two variants of `ssr-5`. Both preserve all 72 Dense images byte for byte. **Refined poses** uses different rotations and translations with the original masks and intrinsics. **Rim geometry** keeps the original cameras and changes the masks in 28 of the 72 frames. Each of the four runs excluded exactly the same frame names as its original 30–80° or 100–150° evaluation. Rebuilt Dense independently per held-out run and used the application runner for both meshes so that their input maps and observed TSDF were shared. Verified the reference and neighbor IDs in all 744 raw, RGB-filtered, and calibrated DMap headers against the restricted model. The saved poses and fitted masks were already estimated on the full capture, so this holdout is conditional on those project inputs and is not a new capture test.

Transferred the existing RGB opening, spoke and edge polygons only after confirming that the evaluation images had identical bytes. Retriangulated the original two-frame pixel tracks using each receiving project's saved cameras. Both images of each scored track were held out from Dense. The fixed maximum two-view reprojection error of two pixels retained all 11 tracks per run. Compare depth within each row, not across poses with different reference depths. [Exact held-out per-frame and per-probe results](../experiments/mesh-holdout/comparison-transfer-results.json)

| Project and sector | Blocked opening pixels, Baseline → Spoke protection | Covered spoke interiors | Paired depth P90 |
| --- | ---: | ---: | ---: |
| Refined poses, 30–80° | 23 → 27 | 3,577 → 3,621 | 0.0363 → 0.0383 |
| Refined poses, 100–150° | 365 → 401 | 3,396 → 3,485 | 0.0373 → 0.0373 |
| Rim geometry, 30–80° | 174 → 100 | 3,568 → 3,602 | 0.0285 → 0.0509 |
| Rim geometry, 100–150° | 426 → 366 | 3,323 → 3,413 | 0.0352 → 0.0352 |

The variant covers more spoke-interior pixels in all four transfers. Opening coverage improves with the rim masks in both folds and regresses with the refined poses in both. In 100–150°, 1,313 of 1,400 baseline edge hits stayed within 0.02 scene units of their original depth with refined poses and 1,373 of 1,441 with rim masks. The edge metric detects a change of visible surface and does not label it as correct or incorrect. The small 30–80° probe set supplies a concrete failure to trace. At `(185, 208)` in frame 12 the candidate puts the surface too close in both projects. On Rim geometry the baseline is 0.0096 units closer than the tracked reference; the candidate is 0.0853 units closer. This single change shifts the paired P90 order statistic. Keep the profile optional in TSDF and inspect the new nearer face and its supporting training data before tuning the rule.

```sh
# Use sectors 30 and 100 in separate fresh workspaces. The scorer uses 50° sectors.
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/comparison_transfer.py" \
  "$transfer_project" "$original_ssr_project" "$new_output_dir" \
  "$sector_annotations" "$suite/ssr-5-spoke-tracks.json" \
  --tools "$tools_dir" --pcl-helpers build/pcl_depth_edges --start 100 \
  --edge-labels "$suite/ssr-5-holdout-100-edge-labels.json"
# For 30–80°, use --start 30 and omit --edge-labels.
```

### Frame-12 near layers and the return of discarded components

Traced the newly visible triangles of `(185, 208)` and the second affected `Refined poses` probe `(357, 210)` in the 30–80° sector. Matched the exact three vertex coordinates in the observed TSDF despite PLY vertex renumbering. Replayed seven-sample RGB, coherent-depth and BRIA votes and compared each exact triangle's membership before component cleanup. The same first-hit change had two different causes.

| Project and frame-12 pixel | Baseline before components | Spoke protection before components | Transfer error to the tracked frame-17 endpoint |
| --- | --- | --- | ---: |
| Refined poses `(185, 208)` | Survived 2% trim, island of 4 faces, area 0.0000509 | Component of 472 faces, area 0.003664 | 1.44 → 2.81 px |
| Refined poses `(357, 210)` | Survived 2% trim, island of 19 faces, area 0.0001129 | Joined the largest component | 2.90 → 5.60 px |
| Rim geometry `(185, 208)` | Rejected by separated depth votes at 2% | Survived at 4%, component of 1,700 faces | 1.97 → 6.84 px |

The target endpoint belongs to the RGB pair already used for the triangulated reference, so transfer error is not a second independent measurement. No extra track from frame 12 to frames 10, 14 or 16 met the existing photometric and forward/backward LK checks for these two pixels. The Rim regression agrees with PCL depth within 0.02 scene units in separated sectors, yet only 2 of 13 previously restored frame-28 faces do. At 0.04, 9 of the 13 recovered faces have separated PCL support, as does the Rim regression. All 13 restored controls are the exact original observed first-hit triangles. PCL is derived from the same depth maps used to build TSDF; the count does not distinguish these near layers. [Exact faces, component areas, training vote bits and RGB residuals](../experiments/mesh-holdout/near-layer-trace-results.json)

**Delete-only island ablation.** Before applying the normal component cutoff to Spoke protection, removed any exact triangle that existed in the baseline pre-component mesh but was discarded by its component cutoff. This leaves eligible all faces originally removed by the depth/RGB trim. In Refined poses 30–80°, both wrong first hits returned to their baseline depths and paired P90 went from 0.03828 back to 0.03630. The rule did not improve Rim geometry 30–80° (P90 stayed 0.05089), as expected for a triangle that was already absent before baseline component cleanup. Across six re-renders, compared with Spoke protection, the ablation left openings unchanged or reopened up to 11 pixels, preserved the 13 frame-28 near hits, and lost 0–9 labeled spoke-interior pixels. It removed 13,969–21,997 final faces. The experiment identifies a failure mode of component reattachment, not a small enough global change to promote for two known rays. Leave the application profiles unchanged. [Per-fold comparison and signed track errors](../experiments/mesh-holdout/island-trim-results.json)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/near_layer_trace.py" \
  "$transfer_project" "$transfer_run" "$baseline_mesh" "$protected_mesh" \
  "$transfer_run/score.json" "$suite/ssr-5-spoke-tracks.json" \
  build/pcl_depth_edges/pcl_depth_edges --baseline-trimmed "$baseline_before_components" \
  --protected-trimmed "$protected_before_components"
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/island_trim.py" \
  "$transfer_project" "$transfer_run/rgb/split.json" "$baseline_mesh" "$baseline_before_components" \
  "$protected_mesh" "$protected_before_components" "$sector_annotations" \
  "$suite/ssr-5-spoke-tracks.json" "$new_output_dir"
# For the two frame-28 controls, use the original ssr-5 workspaces and add
# --restored for near_layer_trace (use residual-report.json in place of score.json)
# or --restoration-control "$residual_trace_json" for island_trim.
```

### Compare the two Rim geometry layers in the same training views

For the held-out Rim geometry ray `(185, 208)` in frame 12, recovered the two world points from the exact Baseline and Spoke protection first hits at Z = 3.29231 and 3.21659. Projected both into all 61 training cameras and traced the first intersection with each mesh along the exact subpixel ray. A nearer mesh hit beyond the 0.02 scene-unit tolerance marks occlusion. Compared signed measured-minus-predicted depth on each layer only when its own mesh made it visible and BRIA did not mark the sampled pixel as background. A zero DMap or missing PCL sample is unknown. [Per-camera projections, intersections and signed residuals](../experiments/mesh-holdout/layer-support-results.json)

| Layer | Exposed, non-background views | Raw nearer than the hypothesis | Raw within ±0.02 | Raw behind the hypothesis | PCL unknown |
| --- | ---: | ---: | ---: | ---: | ---: |
| Baseline, far | 57 | 15 | 22 | 20 | 3 |
| Spoke protection, near | 57 | 3 | 3 | 51 | 32 |

The 57 eligible views are not identical for both layers. On the 53 views that expose both layers in their respective meshes at distinct, valid pixels, the far layer's absolute raw error is lower by more than 0.02 in **46** views, the near layer wins in **2**, and **5** are within that difference. The far layer wins more often in 10 of 11 sampled 30° sectors, with one sector tied. For PCL, 21 pairs remain, with 19 favoring the far layer and 2 favoring the near layer. All its present samples retain the same raw depth class on this ray. In 28 near-layer views PCL has no sample where raw depth lies behind the hypothesis. The protected mesh also hides the far point with a nearer intersection in 13 views where the baseline exposes it. The result favors the far layer on this ray, consistent with the held-out two-image reference (Z = 3.30191). Visibility is conditional on the candidate mesh, the points project to different pixels, and neither depth source is independent of reconstruction. These are not 61 independent observations of geometry. Test the same signed contradiction on the fixed frame-28 restorations before considering a rule. No application parameters changed.

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/layer_support.py" \
  "$rim_geometry_project" "$rim_sector_30_transfer_run" \
  --frame frame_0012.png --xy 185 208
```

### Raw depth contradiction on restored spokes and false near layers

Reused the exact first-hit audit at ±0.02 scene units for all seven first-run and six replay restorations in held-out frame 28. Rechecked both depth rasters against exact ray intersections. Only tested whether the raw observation lies behind the **near** point when that point is exposed in the protected mesh and outside BRIA background. This avoids favoring the near point merely because the original baseline sits over a scene unit farther back. Recorded the median signed and absolute errors within each 30° sector, then weighted measured sectors equally when taking the median across sectors. Unknown depth stayed out of both the denominator and the medians. Applied the same test to both Refined poses frame-12 hits, which were reattached fragments rather than a first-pass depth rejection. [Per-ray and per-sector results](../experiments/mesh-holdout/restored-layer-support-results.json)

| Frozen probe or group | Raw behind among measured views | Sectors with median raw depth behind | Signed raw median across sectors |
| --- | ---: | ---: | ---: |
| Rim geometry `(185, 208)` | 51/57 (89%) | 10/11 | +0.1139 |
| Refined poses `(185, 208)` | 36/37 (97%) | 9/9 | +0.0810 |
| Refined poses `(357, 210)` | 44/58 (76%) | 8/11 | +0.1177 |
| Frame-28 restorations, first run (7) | 30–49% | 20–45% | −0.0277 to +0.0055 |
| Frame-28 restorations, repeat (6) | 45–64% | 36–60% | −0.0071 to +0.0770 |

The direction and frequency of the raw residual separated these cases better than unsigned error alone. The across-sector median absolute raw error reached 0.0846 on a restored ray, larger than the 0.0810 on a wrong Refined poses ray. Rejecting every ray with median signed raw error above 0.02 would also discard the restored `(333, 224)` ray whose median is +0.0770. PCL had only 4–19 observed views per restoration, and its absolute residuals covered values above the disputed Rim ray. Do not promote a PCL support count or fit a production cutoff to these cases.

The 13 restoration instances represent 12 unique image pixels in a local patch of one spoke. Their reference is the original observed TSDF first-hit triangle, not independent measured depth. The three incorrect-hit instances are only two image locations and were already selected because their held-out RGB track disagreed. Both project variants come from the same video. This is a useful diagnostic signal on the known cases. Test its ability to predict RGB transfer error on a different set of held-out rays before applying any new filtering, and use a different capture before changing Mesh. The app pipeline remains unchanged.

```sh
# Generate both --pose-audit JSON inputs with layer_support.py, the Refined
# poses 30–80° transfer run, and --xy 185 208 or --xy 357 210.
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/restored_layer_support.py" \
  "$original_ssr_project" "$experiment/near-layer-trace-results.json" \
  "$experiment/layer-support-results.json" \
  "$original_first_run" "$first_combined_trim/gap_0.04_bria_4.ply" \
  "$original_repeat_run" "$repeat_combined_trim/gap_0.04_bria_4.ply" \
  --pose-audit "$first_pose_audit" --pose-audit "$second_pose_audit"
```

### PCL Topics shortlist for the next Dense experiments

- **First candidate: normals on the original DMap grid.** The current `OrganizedEdgeBase` helper consumes camera Z and exports only `EDGELABEL_OCCLUDED`. `IntegralImageNormalEstimation` instead works on organized XYZ, with a depth-discontinuity setting and a configurable viewpoint. Reuse the XYZ back-projection used by the PCL triangulation helper. Compute normals per camera, rotate them into the common wheel frame, and leave missing or cross-boundary samples unknown. Compare directions without requiring a consistent normal sign across cameras. Parallel surfaces displaced along depth can have the same normal, so normals cannot replace the signed residual and are not independent of DMaps. After recording the raw-only result, compare it with raw plus saved OpenMVS normals and raw plus PCL normals on the same held-out RGB tracks. Track normal coverage at metal edges separately and do not reuse the audit's 0.02 scene-unit tolerance as PCL's depth-change factor. [Current edge helper](../../../CPP/PclDepthEdges/main.cpp) · [Existing OpenMVS normal decoder](../experiments/mesh-holdout/one_sided_patch.py) · [PCL normal estimator and depth-change implementation](https://pointclouds.org/documentation/integral__image__normal_8hpp_source.html)
- **Second candidate: per-view connected patches, before fusion.** `OrganizedConnectedComponentSegmentation` accepts a neighbor comparator. If the normal diagnostic is informative, try joining only adjacent pixels with compatible XYZ depth and normals, while respecting BRIA background and leaving unknown pixels out. Keep source-frame provenance and do not interpret per-view patches as independent votes. If applied to fusion, track reopened windows, first-hit metal-edge retention, and paired depth error. This is distinct from filtering components of the finished mesh. [PCL organized segmentation](https://pointclouds.org/documentation/classpcl_1_1_organized_connected_component_segmentation.html)
- **Separate rim check.** PCL supports `SACMODEL_CIRCLE3D` and a cylinder fit with an axis direction and angular/radius bounds. A circle fit on the same identifiable rim lip across separated sectors can check center, axis and radius before `geomdl` profile fitting. A cylinder is only a test for a locally cylindrical band. Neither model should be fit to the whole wheel or used to generate spoke geometry. Keep measurements in scene units unless metric scale and the measured contour are established. [PCL sample consensus models](https://pointclouds.org/documentation/group__sample__consensus.html) · [Cylinder constraints](https://pointclouds.org/documentation/classpcl_1_1_sample_consensus_model_cylinder.html)

This is a documentation review, not an A/B result. The existing pipeline already uses `OrganizedFastMesh`. Global MLS resampling is lower priority because its ability to interpolate missing surfaces can also bridge true spoke openings. Keep the 25-track raw-only holdout first and leave the app unchanged. [PCL Topics](https://pointclouds.org/documentation/topics.html) · [PCL resampling tutorial](https://pointclouds.org/documentation/tutorials/resampling.html)

### Raw-only layer prediction on the frozen 67 to 62 RGB tracks

Used every one of the 25 existing RGB tracks in the original SSR 300–350° fold. Both RGB frames were withheld from Dense. Verified all 63 raw DMap headers against the restricted COLMAP model, including every recorded reference and neighbor. Cast exact first-hit rays at the saved source pixels on the frozen Baseline and Spoke protection meshes. The first hits agreed with the archived depth rasters within `2e-15` scene units at the 25 integer start pixels. Transferred each hit to the saved, subpixel RGB target in frame 62 using the saved camera calibration. The two poses and RGB images still come from the same video as the reconstruction.

Kept the 0.02 scene-unit depth tolerance and reported equivalent and missing hits separately. The primary predictor was the fraction of measured 30° sectors with median raw depth more than 0.02 behind the near layer, using only exposed non-background samples in that layer's mesh. The paired cross-check used the sector-balanced difference in near versus far absolute residual on common visible views at distinct depth pixels. A paired comparison was directional only above 0.02 scene units and 1 px of RGB error difference. No threshold was chosen using this fold. [Per-track results and geometry inventory](../experiments/mesh-holdout/layer-rgb-holdout-results.json)

Both meshes hit all 25 tracks. **24** have equivalent first-hit depths, and **one** differs by 0.07543 scene units at `(368, 219)`. The Baseline first-hit transfer error is **0.60 px** versus **6.21 px** for Spoke protection. Raw depth lies behind the nearer protected layer in **27/32** measured views and in **7/8** measured sectors by the median rule. On the 32 matched raw views, the sector-balanced absolute-error difference is **+0.0382** scene units, also favoring Baseline. No raw or RGB pairs were missing on the one distinct ray. The rank association is undefined with one eligible pair. This is one corroborating near-layer error, not validation of a filter. The 32 views are observations of one location, not separate test cases.

As a separate, geometry-only inventory, counted changed first hits inside the held-out spoke annotations. Frames 63, 65 and 67 have **169**, **319**, and **264** pixels with two hits that differ by more than 0.02, respectively. They form 22, 35 and 30 eight-connected image regions, not independent physical samples. These regions make it feasible to grow the evaluation by freezing geometry-only candidates and finding RGB matches without looking at raw scores or projected mesh endpoints. Report trackability and duplicates before comparing the depth and normal predictors. No application behavior changed.

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/layer_rgb_holdout.py" \
  "$original_ssr_project" "$sector_300_raw" "$sector_300_rgb" \
  "$suite/ssr-5-spoke-tracks.json" "$sector_300_baseline" \
  "$sector_300_combined_trim/gap_0.04_bria_4.ply" \
  --annotations "$suite/ssr-5-sector-300-annotations.json" \
  --raster "$sector_300_combined_trim/raster"
```

### Blind RGB track selection in changed spoke regions

Exported unsigned boolean masks of `|Zbaseline − Zprotected| > 0.02` inside the frozen spoke labels for frames 63, 65 and 67. The selection/tracking command takes only these masks, the saved RGB images, and the holdout split. It does not read signed mesh differences, candidate endpoints or Dense evidence. There are **87** connected regions, of which 54 contain at most four pixels. Offered at most one source pixel per region, using the maximum 5 × 5 Shi–Tomasi response inside that region. Every region remains in the report, including those without a selected corner or a track. [Frozen masks' hashes, per-region tracks and checks](../experiments/mesh-holdout/blind-spoke-track-results.json)

Used fixed anchors 62 and 70. On every LK step used the existing 15 × 15 window, maximum photometric error of 12, and forward/backward limit of 0.75 px. Required a second path skipping alternate frames to agree within 1 px at each final anchor and at least 4 px of total anchor motion. When both paths have one step they are identical by construction. The initial 1% relative corner threshold offered five candidates and none reached both anchors. Offering every positive regional maximum produced 87 candidates and still zero complete tracks on the nine exported images. These two runs hold the LK gates fixed.

For a separate short-step replay, retained the same 87 candidate starts and fixed anchors, and inserted the original video images between the exported frames without changing the LK gates. Verified the exported frame indices against local RGB matches rather than trusting the reanalyzed import hints. Frames 62–65 matched one video frame earlier than their hints. The search around each hint required a match within 3 mean grayscale levels and a 1-level margin over the next candidate. Matched zero-based indices 234–259 bound the entire 26-image tracking window. Reused the unchanged exported RGB at its verified positions. All nine registered frames in the window belong to the holdout.

**11 / 87** regions reached both anchors. A separate check triangulated the two anchor observations under the saved cameras and projected the point back to the source, which was not used for triangulation. **8 / 11** meet the existing 2 px gate in all three views. Three fail despite coherent RGB paths. Grouping endpoints within 2 px at both anchors by complete-link found no such duplicates in the eight. Seven of the accepted tracks sample the same upper neighborhood of the wheel, so the eight are not independent physical cases. A fit to the saved poses is also not a guarantee that a shiny surface feature is the same material point. Freeze the eight for the next raw-depth and normal comparison before displaying any mesh-predicted endpoints. No app changes.

```sh
PYTHONPATH=python python3 "$experiment/blind_spoke_tracks.py" mask \
  "$suite/ssr-5-sector-300-annotations.json" "$sector_300_combined_trim/raster" "$unsigned_masks"
PYTHONPATH=python python3 "$experiment/blind_spoke_tracks.py" track \
  "$original_ssr_project/temp/dense/images" "$sector_300_raw/split.json" "$unsigned_masks" \
  --all-positive-corners --video "$original_video" \
  --video-import "$original_ssr_project/video_import.json" > "$frozen_video_tracks"
PYTHONPATH=python python3 "$experiment/blind_spoke_tracks.py" verify \
  "$frozen_video_tracks" "$original_ssr_project/temp/dense/sparse" "$sector_300_raw/split.json"
# Omit --video and --video-import for the exported-frame comparison.
# Also omit --all-positive-corners to reproduce the original 1% gate.
```

### OpenMVS and PCL normals on the frozen eight RGB tracks

Kept the eight previously accepted RGB tracks and the exact Baseline and Spoke protection meshes. All eight have distinct first hits, with Spoke protection nearer. Classified RGB preference only when both anchors gave the same layer an advantage greater than 1 px each. Logged projected endpoint separation so a geometrically unresolved anchor would be reported separately. Four tracks have no directional RGB label at that margin. Among the other four, three favor the near hit and one favors the far hit. Anchor errors and the two hypotheses for every ray are reported separately. The fits use saved poses and one capture and are not metric ground truth. [Frozen per-track and per-view comparison](../experiments/mesh-holdout/layer-normal-holdout-results.json)

For each exact first-hit triangle, rotated its normal into the training camera and compared it to the DMap normal using the unsigned angle. Counted paired views only where both own meshes expose the layer, the pixels are distinct, BRIA does not label background, and both raw depths are valid. Compared saved OpenMVS normals and PCL `AVERAGE_3D_GRADIENT` on camera-space XYZ with missing or BRIA background depth as NaN, a 5 px smoothing setting and a 0.0025 depth-change factor. Missing normals were not votes. Aggregated within 30° sectors and weighted observed sectors equally. The fixed joint contrast adds `0.02 × angle_difference / 30°` to the absolute depth residual difference before aggregation. The coefficient is diagnostic, not calibrated. Depth and joint ties use 0.02 scene units, normal-only ties use 10°. [Optional PCL helper](../../../CPP/PclDepthEdges/normals.cpp)

| Evidence on the four directional tracks | Matches both RGB anchors | Opposes both | Tie | No data |
| --- | ---: | ---: | ---: | ---: |
| Raw, all valid view pairs | 1 | 3 | 0 | 0 |
| Raw + OpenMVS normals, all valid pairs | 1 | 3 | 0 | 0 |
| Raw, exact common subset for both normal methods | 1 | 1 | 1 | 1 |
| Raw + OpenMVS normals, common subset | 1 | 1 | 1 | 1 |
| Raw + PCL normals, common subset | 1 | 1 | 1 | 1 |

Across all eight rays, there are 309 paired raw view observations. Saved OpenMVS normals are available at both pixels for all 309. PCL normals are available at both pixels for just **20** pairs and have no paired sample on four rays. The apparent improvement in raw-plus-PCL counts is therefore the changed denominator, not a corrected choice. On the exact same common pairs neither joint score changes the raw-only decision on any directional track. Normal-only choices can differ, but OpenMVS angular error alone agrees with only 1 of 4 directional tracks on its full sample, and PCL angular error alone agrees with only 1 of 4. Their evidence derives from the same stereo depth, and the exact triangle normal is sensitive to local faceting.

On the three RGB-supported near hits, raw depth still lies behind the candidate in **24/37**, **42/58** and **33/45** visible observations, with signed sector medians behind in **7/10**, **8/11** and **8/10** sectors. This is a direct counterexample to treating multisector depth-behind votes as certain free space. Across all 309 paired samples, 160 are outside 0.02 for both candidates. A good normal there may describe the wrong layer. Do not tune the weights or promote a new filter. Inspect candidate support in training RGB separately from the same DMaps, keeping the anchors excluded and accounting for the fact that seven tracks come from one small neighborhood. Nothing in the application pipeline changed.

```sh
cmake -S CPP/PclDepthEdges -B build/pcl_depth_edges
cmake --build build/pcl_depth_edges --target pcl_depth_normals
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/layer_normal_holdout.py" \
  "$original_ssr_project" "$sector_300_raw" "$sector_300_rgb" \
  "$experiment/blind-spoke-track-results.json" "$sector_300_baseline" \
  "$sector_300_combined_trim/gap_0.04_bria_4.ply" "$PWD/build/pcl_depth_edges/pcl_depth_normals"
```

### Training RGB agreement for the frozen near and far layers

Started with opposite cases `0065:10` and `0065:17` and reran the unchanged protocol on all eight frozen tracks. Put the same 9 × 9 stencil on two parallel planes through the exact mesh hits. The primary orientation is frontoparallel to the source track camera. Two sensitivity replays use the far or near triangle normal as a shared orientation for both candidates. Projected the stencils into training RGB only, without loading any held-out image pixels. The source annotation and the frame-62 / frame-70 endpoints provide the separate evaluation labels. Both candidate centers must be visible in their own mesh and BRIA foreground. RGB uses bilinear interpolation with all four neighbors inside foreground. The two hypotheses share one set of valid stencil indices across both views in every pair. [Per-ray scores, view diagnostics and sector summaries](../experiments/mesh-holdout/layer-rgb-support-results.json)

Used training pairs separated by 30–60°. Compared full common-patch ZNCC, the four-connected region of the center after combining the four projected Canny barriers, and a center-weighted control that keeps the same number of pixels as the one-sided patch. Require at least 24 offsets and a grayscale standard deviation of at least 3 for both hypotheses. Identical pair sets are used when comparing the three modes. Took the median score contrast within each 30° sector pair, then gave each sector pair equal weight. Positive `NCC_near − NCC_far` favors the nearer layer. Tested whether the same source pixel would move by more than 1 px between the two hypothesis warps in both directions. Kept those statistics separate from the original angular range result. These are view-pair observations of the same physical points, not independent sample counts.

| Track | Both withheld RGB endpoints prefer | Full frontoparallel pairs | Full ZNCC contrast | With >1 px parallax in both directions | Comparable one-sided pairs |
| --- | --- | ---: | ---: | ---: | ---: |
| `0063:9` | near | 36 | −0.698 | −0.641 | 0 |
| `0065:10` | near | 97 | −0.214 | −0.209 | 0 |
| `0065:16` | near | 22 | −0.479 | −0.479 | 2 |
| `0065:17` | far | 100 | +0.080 | +0.080 | 0 |

The raw full-window preference points the opposite way on all four directional cases with the primary orientation. Requiring observable differential parallax does not reverse any of those directions. Both alternative tangent orientations still favor far on the three near controls. On `0065:17` both tangent orientations change the sign to weakly favor far, so the RGB preference depends on the assumed local shape. Across all eight tracks, **10 / 448** full frontoparallel pairs also provide a scored one-sided and count-matched comparison. In the directional subset the count is **2 / 255**, and both belong to `0065:16`. The one-sided contrast there is −1.096, also opposite the held-out result. These numbers do not justify using the score or relaxing the contour gate to increase its apparent coverage. The paired center visibility does not certify visibility across the whole patch.

After computing photometric scores, separately checked the calibrated raw 3 × 3 depth neighborhoods. The near candidate's center depth residual has a median of +0.140 on `0065:10` and +0.105 on `0065:17`, even though the anchors prefer opposite layers. A maximum adjacent-neighbor jump greater than 0.02 occurs in 24 of 60 and 24 of 51 near-center neighborhoods, respectively. Raw patch depths neither select nor veto any RGB sample. The two current warps can still compare different pieces of texture because their training-source centers differ. For the next replay, use exactly the same training-source RGB patch for both warps and count where there is no shared visible support. Leave the current application profiles unchanged.

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/layer_rgb_support.py" \
  "$original_ssr_project" "$sector_300_raw" "$sector_300_rgb" \
  "$experiment/blind-spoke-track-results.json" "$sector_300_baseline" \
  "$sector_300_combined_trim/gap_0.04_bria_4.ply" \
  --ids frame_0063.png:9 frame_0065.png:2 frame_0065.png:6 frame_0065.png:10 \
        frame_0065.png:16 frame_0065.png:17 frame_0067.png:7 frame_0067.png:11
# Without --ids, run only the two frame-65 controls. Add --with-pairs to dump individual view-pair scores.
```

### One training reference patch for both layer warps

Replayed all eight frozen rays with exactly one sampled RGB reference patch per training source view. The source pixel is the midpoint of the two original projected centers, and each center must be at most 4 px away, the half-width of the fixed 9 × 9 patch. Intersected each source ray with both parallel planes at the frozen hits. The shifted center must remain visible on both respective meshes and lie in BRIA foreground. Separated failures of this necessary center check from stricter coverage at the center and four axial offsets of ±2 px. Even the five-probe check is not proof that the whole window belongs to both surfaces. For each original center-visible training pair at 30–60°, used the same patch pixels for both target transfers, applying the unchanged full, one-sided and count-matched controls. The target shift between hypotheses must exceed 1 px and the shifted centers must again pass the visibility check. Repeated with the other camera as source, reported the two contrasts separately, and separated agreeing and conflicting directions. The two midpoints can select different physical neighborhoods, so the reverse comparison serves as a consistency check. Logged how many of the five forward probes land inside the reverse window under both warps. No DMap values or held-out RGB pixels were loaded. [Shared source, view coverage and reciprocal scores](../experiments/mesh-holdout/shared-source-rgb-results.json)

| Shared plane orientation | Candidate source-view instances | Midpoint centers farther than 8 px apart | Usable shared centers | Full scores in one direction | Pairs scoring in both directions |
| --- | ---: | ---: | ---: | ---: | ---: |
| Frontoparallel | 321 | 241 | 20 | 32 | 2 |
| Far tangent | 321 | 241 | 19 | 31 | 2 |
| Near tangent | 321 | 241 | 53 | 150 | 25 |

For the primary orientation, 58 more views do not show both surfaces at the shared center, and two have a plane intersection behind the camera. Among 157 source-view instances on the four tracks with a directional held-out label, 149 fail the overlap-radius check, seven fail shared-center visibility, and one yields a source window but fails target visibility. **None of the four directional tracks yields a full single-direction comparison in any of the three orientations.** Every reciprocal result in the table comes from the same ambiguous track `0067:11`. Its two frontoparallel comparisons split 1 agreeing / 1 conflicting by sign. The near-tangent replay splits 15 / 10 and its one reciprocal one-sided comparison conflicts. Across the three orientations no reciprocal pair passes the stronger source check at all five points in both cameras. This is missing comparable support, not a result about which layer is correct.

The previous independently centered patches could score hundreds of cross-view pairs because they did not need a common source location. The shared-patch replay isolates that gap directly. Do not enlarge windows or relax this support check to manufacture coverage on these eight rays. Leave the application profiles and default mesh unchanged. Validate the fixed profiles on a separate wheel recording when available. A parallel next step is the already specified comparison of posed depth estimators with the same fusion. [Pose-conditioned depth benchmark](03-pose-conditioned-depth-benchmark.md)

```sh
PYTHONPATH=python OPENBLAS_NUM_THREADS=1 python3 "$experiment/shared_source_rgb.py" \
  "$original_ssr_project" "$sector_300_rgb" "$experiment/blind-spoke-track-results.json" \
  "$sector_300_baseline" "$sector_300_combined_trim/gap_0.04_bria_4.ply"
# Add --with-pairs for every attempted direction and its rejection reason.
```
