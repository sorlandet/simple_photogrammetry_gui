# 16: Turntable photogrammetry videos

**What to build:** Select Video offers Turntable for a spinning object filmed from a fixed camera. OpenCV and SciPy estimate the period and camera tilt from the source frames. The operator picks an angular step for one full revolution. The project keeps the measured angles and uses them for its COLMAP camera poses. BRIA RMBG-2.0 masks the background, and OpenMVS uses the undistorted masks when building the dense cloud. Ordinary video import stays on [card 07](07-start-from-a-video.md).

**Blocked by:** turntable-dense-accuracy#02

**Stage:** review

**Next:** Проверить лицевую часть SSR после разбора пропусков спиц в TSDF. На трёх отложенных секторах штатный меш закрыл все размеченные просветы.

- [x] Mask model is rembg's `bria-rmbg` (BRIA RMBG-2.0)
- [x] Select Video offers Turntable as its own choice
- [x] The app estimates the period and tilt, then exports distinct original frames over a single full revolution
- [x] The angular choices give 120 frames at 3°, 90 at 4°, 72 at 5°, and 36 at the 10° debug step. Incomplete turns and steps with too few source frames are handled.
- [x] The saved angles drive the camera poses, and OpenMVS ignores the background using masks in the undistorted image coordinates
- [x] The near-duplicate warning does not treat a continuous turn, or a clip that loops, as one photo to keep
- [x] A wheel clip reconstructs to a recognisable rim and opens in Scene
- [ ] Verify that the mesh preserves the shape of the face, spokes, and openings on the glossy wheel clip

**Source:** "foreground masking for turntables" in NinjaKristo/simpogramm's SUGGESTIONS.md; no fork implements it. The moving-camera video path is card 07.

**Size:** a research spike first.

## Comments

**2026-12-03, face of SSR.** Dense kept 4 of 101 depth maps, so the face was a broken figure. Giving OpenMVS the frames beside each photo on the turn kept all 101 depth maps and 190,788 points. That cloud was meshed and textured back onto SSR. The next turntable job writes `temp/turntable_neighbors.txt` and passes it to DensifyPointCloud.

**2026-12-03, app test of wheel4038.** Retriangulation was deleting the turntable model. A turntable mapper now skips it. Retry then reported "Limited alignment: 22 of 22 photos aligned, 155 points. Continuing." Dense fusion still wrote no depth maps, so there is no `model_dense.ply`. The mesh step now stops once with "DensifyPointCloud wrote no point cloud, so there is nothing to mesh" instead of launching PoissonRecon ten times.

**2026-12-03, thin cloud continues.** A turntable that registered its frames is limited, not poor, when the cloud is under 500 points, so the job continues. A turntable that missed the photos is still poor. A walk-around under 500 points is still poor. A turntable project gets a Mask tab after Sources. It shows the files in `temp/image_masks`.

**2026-12-03, turntable path.** Select Video has a Turntable choice. The job stays sequential with one shared camera, and the near-duplicate check keeps every frame. After the photos are scaled, `python/turntable_masks.py` runs rembg's `bria-rmbg`, thresholds the matte at 128, and writes `frame_0001.jpg.png` for COLMAP's `--ImageReader.mask_path`. rembg lives in the tools folder `rembg-venv`, not in `build_tools.sh`. One frame of rims1 (`frame_0001.jpg`, 898×506) produced a mask of the same size, 150400 white pixels and 303988 black. The wheel reconstruction is still open: it needs a full turn and a mark on the object.

**2026-12-03, local weights.** vehicle-studio already had rembg's `bria-rmbg` at `~/.rembg/models/bria-rmbg/bria-rmbg.onnx` (1,024,331,469 bytes, sha256 `5b486f08200f513f460da46dd701db5fbb47d79b4be4b708a19444bcd4e79958`, the checksum rembg 2.0.87 expects). A copy is at `models/bria-rmbg/bria-rmbg.onnx` and `.gitignore` keeps it out of the repo.

**2026-12-03, mask model.** The cutout is rembg's `bria-rmbg`, BRIA RMBG-2.0. It runs at 1024×1024 and returns a soft gray matte, which the app thresholds so the background is black. COLMAP ignores only black pixels. Each mask is the image name plus `.png` (`frame_0001.jpg.png`) and matches the size of the scaled frame in `temp/images_scaled`. The weights are CC BY-NC 4.0, and this app is GPLv3, so the model file stays out of the repo and out of `build_tools.sh`. rembg itself is MIT and runs on CPU. A gray rim, a looping clip, and an unmarked rim can still fail after the room is removed.

**2026-12-03, rims1 on the ordinary video path.** `1109945093-preview.mp4` became project rims1: 80 frames, 898×506, sequential matching, overlap 30, one shared camera, no frames left out. Alignment kept 0 reconstructions. The pose graph contradicted itself and bundle adjustment deleted every 3D point. An earlier run of the same clip had 40 frames, and the near-duplicate check grouped all of them because the picture repeats about every 8 frames (frame_0006 and frame_0014 were identical). SSR (`IMG_4037.mp4`, 20 frames at 1280×720, 10 registered, 776 points) is a moving-camera clip and stays on the card 07 path. A rim looks almost the same after a small turn, so the wheel test needs a full revolution and a visible mark on the object.

**2026-12-04.** Re-tested `IMG_4037.mp4` as a turntable clip for `da3c95f`. The return of the SSR marking corroborated a period of 7.77 s. The estimated tilt from the rotation axis was 46.2°. All four steps exported the expected number of unique 1280×720 JPEGs. The 10° run used 36 frames and saved their measured angles in `turntable_capture.json`.

The first 10° mesh included extensive background. Of 173,991 dense points, 40,111 fell outside the BRIA mask in every contributing view. With masks enabled, the recognisable wheel rim was visible in the macOS Scene tab of `IMG_4037 — Turntable 10° masked`. The spokes and openings still differ from the video. A separate COLMAP experiment seeded from the measured poses reached a mean reprojection error of 0.88 px after bundle adjustment, with no visible improvement to the face geometry. That experiment remains separate from the app pipeline.

Before pushing `da3c95f`, 185 Flutter tests passed with 4 skipped. `python3 python/turntable_poses.py --check` passed. The tests cover a partial turn with repeated spokes, sampling with too few frames, camera projection, and delivery of the masks to OpenMVS when resuming dense reconstruction.

**2026-12-04, reviewing inputs in ssr-5.** Reanalyzed `IMG_4037.mp4` with `python3 python/turntable_poses.py --video IMG_4037.mp4 --analyze`. The estimated period was 7.77 s and total visible rotation 443.1°. Five evenly spaced exported photos matched source frame indices 35, 88, 148, 208, and 265. Saved the replay in `video_import.json` with `reanalyzed` set to true. The **Sources → Video** view uses the original camera angles from `turntable_capture.json` and displays the replayed rotation separately. It reports 72 imported photos with a nominal 5° step. New imports save the original estimate during frame export. **Sources → Masks** shows the mask files. [Input view](../../../lib/projects/project_sources_view.dart)

**2026-12-04, feature database with fixed cameras.** **Cameras → Poses** shows the original turntable cameras. **Cameras → COLMAP** opens the feature database folder and shows matching statistics, prepared images, undistorted images, and available sparse model files. To reproduce the feature run with COLMAP 4.2.1, run `python3 python/turntable_colmap_features.py "$project_dir" --colmap /opt/homebrew/bin/colmap` or click **Build feature database**. Extraction uses the masks in `temp/image_masks` and the shared intrinsics from `temp/sparse/0`. Matches use offsets of 1, 2, 3, and 6 frames, including across the start of a full turn. The script joins database image IDs to saved poses by filename and verifies the fixed camera model after `point_triangulator`. `ssr-5` contains 184,018 SIFT keypoints, 288 verified pairs, 75,894 verified matches, and 4,897 sparse points with mean reprojection error of 1.35 px. The database, statistics, and sparse model are in `temp/colmap_features`. [Implementation](../../../python/turntable_colmap_features.py) · [COLMAP known-pose procedure](https://colmap.github.io/faq.html#reconstruct-sparse-dense-model-from-known-camera-poses)

The exploratory run triangulated 4,992 points at 1.34 px mean reprojection error. A 2 px Sampson gate computed from the saved poses kept 27,547 of its 75,953 COLMAP-verified matches. Rerunning triangulation gave 3,586 points at 1.00 px mean reprojection error. Across six annotated views, the tracked observations in labeled spoke polygons changed from 164 to 158, with zero observations in the labeled opening polygons for both variants. These measurements use views from the reconstruction. The app uses the ungated feature database so it can be examined and compared against later filters.

**2026-12-05, camera model review.** `ssr-5` exports one shared `SIMPLE_PINHOLE` camera for all 72 frames. The 1280 × 720 model uses `f=1536 px` from `1.2 × max(width, height)` and uses the median mask ellipse center as the initial principal point `(577.289, 344.405)`. COLMAP documents this model for images with negligible or previously corrected distortion. The fixed-camera feature run measures agreement under this estimated calibration. Compare it with a single shared `SIMPLE_RADIAL` camera and test held-out tracks and Dense geometry before changing the pipeline. Preserve the measured angular steps while accounting for any changes in camera orientation and lateral offset. [COLMAP camera models](https://colmap.github.io/cameras.html) · [Current camera calculation](../../../python/turntable_poses.py#L544)

**2026-12-05, completed the comparison.** The fitted radial model occupied fewer opening pixels at the cost of higher spoke depth P90. With the original focal length, the radial-only variant occupied more opening pixels in both reserved sectors. The eight dense runs and the fit sensitivity are recorded in the [calibration comparison](../../turntable-dense-accuracy/issues/03-pose-conditioned-depth-benchmark.md#camera-calibration-ab-on-ssr-5).

**2026-12-05, COLMAP rig review.** `colmap model_analyzer --path "$project_dir/temp/colmap_features/sparse"` reports one rig, one camera and 72 registered frames. A COLMAP rig holds fixed transforms between sensors that expose at the same frame. The turntable constraint relates the 72 frame poses through measured angles and a shared axis. Keep that relationship in the turntable pose model. Rig support is relevant to a future simultaneous capture with cameras mounted at different heights and calibrated relative to each other. [COLMAP rig support](https://colmap.github.io/rigs.html)

**2026-12-05, COLMAP model format review.** Exported the current `temp/colmap_features/sparse` model with `colmap model_converter --input_path "$project_dir/temp/colmap_features/sparse" --output_path "$export_dir" --output_type TXT`. Followed every `points3D.txt` track observation by `IMAGE_ID` and zero-based `POINT2D_IDX` through `images.txt` and checked that each references the same 3D point. All 19,635 observations across 4,897 points passed the check. The median track has three observations over a 10.72° minimal circular arc from the saved capture angles. For camera diagnostics, project these tracks and their residual vectors onto the source images. The angular arc distinguishes adjacent-frame support from features observed widely around the rim. Recompute residuals after any pose or calibration experiment. [COLMAP output format](https://colmap.github.io/format.html#points3d-txt)

**2026-12-05, constrained BA.** Fitted a shared orbit from COLMAP training tracks with saved angular increments. Held-out track P90 improved in both sectors, with consistent tilt corrections near −1.6°. Repeated Dense runs lowered median transfer error but moved P90 in opposite directions. Fusion reproduced the variation on its frozen depth maps. [End-to-end comparison and commands](../../turntable-dense-accuracy/issues/03-pose-conditioned-depth-benchmark.md#axis-constrained-bundle-adjustment-on-ssr-5)

**2026-12-05, interactive sparse model.** **Cameras → COLMAP → Inspect 3D tracks** opens the bundled COLMAP Web Viewer against the binary sparse model. The prepared source images are fetched by image ID as observations and cameras are selected. On `ssr-5`, Playwright loaded 72 images, selected point 4287 with three observations and selected image 68 (`frame_0068.png`). A separate native WKWebView check rendered point 4287 and its observation images. The viewer is bundled with its parser worker and license notices. [Viewer integration](../../../assets/colmap_viewer/README.md)

**2026-12-05, CLI guided geometric verification.** Homebrew COLMAP 4.2.1 reverified the same 101,200 raw SIFT correspondences using the known camera poses. The 2 px run accepted 11,692 correspondences absent from the original set of verified matches. Each branch retriangulated from the same binary model with existing points cleared. All 72 poses and the shared intrinsics passed the fixed-camera check against the saved model. Reprojection statistics are measured on each branch's own observations. [COLMAP CLI commands](https://colmap.github.io/cli.html#commands)

| Verification | Nonempty pairs | Verified matches | Sparse points | Tracks with ≥3 views | Mean / P90 reprojection error |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original | 288 | 75,894 | 4,931 | 3,815 | 1.34 / 2.44 px |
| Guided, 4 px | 286 | 49,576 | 7,070 | 6,039 | 1.28 / 2.23 px |
| Guided, 2 px | 253 | 39,303 | 5,483 | 5,239 | 1.05 / 1.82 px |

The two reserved sectors were then used to fit axis-constrained BA and replay Dense twice per guided variant. The 4 px variant gave the tightest range of Dense transfer P90 in both sectors. [Held-out experiment](../../turntable-dense-accuracy/issues/03-pose-conditioned-depth-benchmark.md#guided-matching-upstream-of-axis-constrained-bundle-adjustment)

```sh
project_dir="$HOME/Documents/Simple Photogrammetry/ssr-5"
source_dir="$project_dir/temp/colmap_features"
run_dir="$(mktemp -d /private/tmp/ssr5-guided.XXXXXXXX)"
for variant in original 4 2; do
  run="$run_dir/$variant"
  mkdir -p "$run/sparse"
  cp "$source_dir/database.db" "$run/database.db"
  if [ "$variant" != original ]; then
    colmap guided_geometric_verifier --input_path "$source_dir/sparse" \
      --database_path "$run/database.db" --num_threads 8 \
      --TwoViewGeometry.max_error "$variant"
  fi
  colmap point_triangulator --database_path "$run/database.db" \
    --image_path "$project_dir/temp/images_scaled" --input_path "$source_dir/sparse" \
    --output_path "$run/sparse" --clear_points 1 --refine_intrinsics 0 \
    --Mapper.fix_existing_frames 1 --Mapper.num_threads 8
  colmap model_analyzer --path "$run/sparse"
done
```

### Measured rim dimensions in project Settings

Enter the outside flange diameter and total flange-to-flange width in millimeters. The optional PCD is the diameter of the circle through the bolt centers. For the external silhouette, use the observed lip from the masks and the width-to-radius ratio. Retain the saved intrinsics and angular increments. The fit takes median contour supports across samples where the front lip bounds the projection, excluding supports clipped by the image edge. The cylinder's full projection limits the masks, with padding based on the fit residual. Original holes in the foreground masks remain visible. Applying PCD as a pose constraint requires observed bolt centers and their plane relative to the front lip. [Circle projection model](https://pmc.ncbi.nlm.nih.gov/articles/PMC13611815/) · [Implementation](../../../python/turntable_wheel_geometry.py)

On a copy of `ssr-5`, used **460 × 228 mm as illustrative inputs**. The measured project dimensions are still required for a physical scale. The front lip fit had a 0.48 px support residual at P75 over 57 directions. The 3 px padding and fitted envelope trimmed 0.22% of foreground pixels across 72 frames. The first fit, which included directions affected by the lower barrel and table, estimated 21.4° of tilt. The fitted front lip estimated 44.5° versus the video estimate of 46.2°. On RGB spoke pairs the pose transfer P90 changed from 0.934 to 0.897 px in the first sector and from 0.641 to 1.286 px in the second. The branch therefore uses the source camera poses by default. The separate fitted-pose option supports comparisons on recordings with measured flange dimensions. [Projection and clipping tests](../../../python/test_turntable_wheel_geometry.py) · [Branch resume test](../../../test/refined_turntable_project_test.dart)

A separate `ssr-5` project with the fitted masks and source camera poses completed COLMAP undistortion, OpenMVS densification, and mesh reconstruction through `Mesh ready`.

```sh
OPENBLAS_NUM_THREADS=1 python3 python/turntable_wheel_geometry.py "$project_dir" --output "$rim_fit_output"
```

### Factory wheel markings in project Settings

The `ssr-5` factory sticker specifies `17×8.0 · ET+24 mm · 4×100`. Settings store the nominal size in inches, signed offset in millimeters, bolt count, pitch circle diameter, and the data source. The bolt pattern is shown once. The offset describes the hub mounting plane relative to the rim centerline. Constraining landmarks still requires their observed positions and their axial plane. [Settings test](../../../test/project_wheel_geometry_test.dart) · [Fitting input test](../../../python/test_turntable_wheel_geometry.py)

### Rim mask fitting without flange measurements

Fit the visible lip as a perspective projection of a unit circle. With width unknown, take the convex hull of the projected lip and the vanishing point of the axis extending away from the camera. Every point of a coaxial barrel with radius at most the front lip radius, at any depth behind the lip, projects within this hull. Use only directions in which the seed lip bounds this projection and has sufficient uncropped samples. SciPy's Cauchy loss limits the influence of isolated clutter in those directions. Keep the existing fit with the measured cylinder when measurements are available. The factory marking remains available as metadata, and `mm_per_scene_unit` is null for the fit without measurements. [Projection and mask regression tests](../../../python/test_turntable_wheel_geometry.py)

On `ssr-5`, ran the tool with the saved factory marking and no outer measurements. Across the 72 images it removed 0.202% of the nonzero input mask pixels. The fitted tilt was 44.46°, with a 0.48 px support residual at P75 and 3 px padding. This residual measures agreement with the fitted mask contours. Visual inspection on six frames omitted from fitting showed a clipped table patch on frame 32 (4,687 pixels), small clipped background patches on frame 66 (219 pixels), and no clipping on frames 8, 27, 42, and 71. The separate reconstruction reused the original camera poses and reached `Mesh ready` after COLMAP undistortion and OpenMVS Dense. The complete mesh quality needs a controlled comparison with the original masks.

`geomdl` offers spline interpolation and least-squares curve or surface approximation. Those tools can describe a measured profile. Free-form curve fitting does not enforce circularity or share the turntable axis, so the rim envelope uses the existing perspective circle fit. [geomdl fitting API](https://nurbs-python.readthedocs.io/en/latest/module_fitting.html)

The Dense experiment uses `geomdl` on a selected front flange band and exports a separate OBJ in the reconstruction coordinate frame. [Front flange profile results](../../turntable-dense-accuracy/issues/03-pose-conditioned-depth-benchmark.md#front-flange-profile-from-the-saved-dense-reconstruction)

**Sources → Masks** defaults to the rim-refined gallery after a fit and exposes the input masks alongside it. The same tab offers preview, reconstruction, and refitting. A refit builds the complete replacement before publishing it. [Gallery regression test](../../../test/project_shell_test.dart) · [Refit regression test](../../../python/test_turntable_wheel_geometry.py)
