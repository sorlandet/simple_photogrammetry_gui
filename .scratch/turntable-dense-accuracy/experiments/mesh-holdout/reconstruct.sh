#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 5 ]]; then
  echo "Usage: bash $0 PROJECT NEW_OUTPUT TOOLS_BIN SECTOR_START SECTOR_WIDTH" >&2
  exit 2
fi

project="$(cd "$1" && pwd)"
mkdir "$2"
output="$(cd "$2" && pwd)"
tools_dir="$(cd "$3" && pwd)"
repo="$(cd "$(dirname "$0")/../../../.." && pwd)"
mvs="$tools_dir/OpenMVS"
pcl="${SPG_PCL_DIR:-$repo/build/pcl_depth_edges}"
export OPENBLAS_NUM_THREADS=1

build_poisson() (
  mkdir "$2"
  cd "$2"
  "$tools_dir/PoissonRecon" --in "$1" --out model_surface.ply --depth 10 \
    --density --pointWeight 10 --samplesPerNode 2 --confidence --threads 4 > poisson.log 2>&1
  "$tools_dir/SurfaceTrimmer" --in model_surface.ply --out model_surface_cleaned.ply \
    --trim 4 --ascii --removeIslands > trim.log 2>&1
  "$tools_dir/decimateMesh" -m "$PWD/model_surface_cleaned.ply" -o "$PWD" -t 0.1 > decimate.log 2>&1
  test -s model_surface_decimated.ply
)

common=(--input-file model_colmap.mvs --mask-path openmvs_masks --ignore-mask-label 0
  --view-neighbors-file turntable_neighbors.txt --max-resolution 1024 --roi-border 10
  --gpu-device cpu --max-threads 8)

fuse_unchanged() (
  cd "$1"
  shasum -a 256 depth*.dmap > frozen.sha256
  "$mvs/DensifyPointCloud" "${common[@]}" --working-folder "$PWD" --output-file fused.ply \
    --geometric-iters 0 --postprocess-dmaps 0 --fusion-prior-weight 4 > fusion.log 2>&1
  shasum -a 256 -c frozen.sha256 > verified.log
)

python3 "$repo/python/turntable_holdout.py" prepare "$project" "$output/raw" --start "$4" --width "$5"
(
  cd "$output/raw"
  "$mvs/InterfaceCOLMAP" --working-folder "$PWD/dense" --input-file "$PWD/dense" \
    --output-file "$PWD/model_colmap.mvs" > import.log 2>&1
  "$mvs/DensifyPointCloud" "${common[@]}" --working-folder "$PWD" --output-file maps.mvs \
    --fusion-mode 1 --geometric-iters 2 > maps.log 2>&1
)
fuse_unchanged "$output/raw"
build_poisson "$output/raw/fused.ply" "$output/stock"

python3 "$repo/python/turntable_free_space.py" "$project" "$output/raw" "$output/rgb"
fuse_unchanged "$output/rgb"
build_poisson "$output/rgb/fused.ply" "$output/rgb-poisson"

mkdir "$output/calibrated"
cp "$output/rgb"/depth*.dmap "$output/calibrated"
for item in dense model_colmap.mvs openmvs_masks turntable_neighbors.txt split.json; do
  ln -s "$output/rgb/$item" "$output/calibrated/$item"
done
(
  cd "$output/calibrated"
  "$mvs/DensifyPointCloud" "${common[@]}" --working-folder "$PWD" --output-file calibrated.mvs \
    --fusion-mode 1 --geometric-iters 0 --postprocess-dmaps 8 > confidence.log 2>&1
)
python3 "$repo/python/turntable_pcl_mesh.py" "$output/rgb" "$output/pcl.ply" \
  --pcl-triangles "$pcl/pcl_depth_triangles" > "$output/pcl.json"
python3 "$repo/python/turntable_tsdf.py" "$output/rgb" "$output/pcl.ply" "$output/pcl.json" \
  "$output/observed.ply" --voxel 0.005 --truncation 0.06 --recover-boundary observed > "$output/observed.json"
python3 "$repo/python/turntable_mesh_free_space.py" "$project" "$output/calibrated" \
  "$output/observed.ply" "$output/trimmed.ply" --combine-free-space \
  --match-raw-confidence "$output/rgb" --pcl-depth-edges "$pcl/pcl_depth_edges" > "$output/trimmed.json"
python3 "$repo/python/turntable_mesh_components.py" "$output/trimmed.ply" "$output/tsdf.ply" \
  --min-area 0.0004 > "$output/components.json"
