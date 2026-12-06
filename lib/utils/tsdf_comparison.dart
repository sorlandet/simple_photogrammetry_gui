import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

const tsdfComparisonEntry = 'turntable_tsdf_preview.py';
const tsdfComparisonModules = [
  'turntable_free_space.py',
  'turntable_holdout.py',
  'turntable_mesh_components.py',
  'turntable_mesh_free_space.py',
  'turntable_pcl_mesh.py',
  'turntable_tsdf.py',
];

typedef TsdfComparison = ({File baseline, File protected});

TsdfComparison? tsdfComparison(String project) {
  if (project.isEmpty) return null;
  final experiments = path.join(project, 'experiments');
  try {
    final manifest = File(path.join(experiments, 'tsdf-comparison.json'));
    if (!manifest.existsSync()) return null;
    final json = jsonDecode(manifest.readAsStringSync());
    final generation = json is Map ? json['generation'] : null;
    if (generation is! String ||
        !RegExp(r'^tsdf-review-[0-9a-f]{32}$').hasMatch(generation)) {
      return null;
    }
    final baseline = File(path.join(experiments, generation, 'baseline.ply'));
    final protected = File(path.join(experiments, generation, 'protected.ply'));
    final root = Directory(project).resolveSymbolicLinksSync();
    for (final mesh in [baseline, protected]) {
      if (mesh.statSync().size <= 0 ||
          !path.isWithin(root, mesh.resolveSymbolicLinksSync())) {
        return null;
      }
    }
    return (baseline: baseline, protected: protected);
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
}

bool tsdfComparisonInputsReady(String project) {
  if (project.isEmpty) return false;
  return const [
        'turntable_capture.json',
        'temp/model_colmap.mvs',
        'temp/turntable_neighbors.txt',
      ].every((file) => File(path.join(project, file)).statSync().size > 0) &&
      const [
        'temp/dense/images',
        'temp/images_scaled',
        'temp/image_masks',
        'temp/openmvs_masks',
      ].every((folder) => Directory(path.join(project, folder)).existsSync());
}

List<String> tsdfComparisonArguments(String tools) {
  final suffix = Platform.isWindows ? '.exe' : '';
  final localBuild = path.join(
    Directory.current.path,
    'build',
    'pcl_depth_edges',
  );
  bool hasPcl(String folder) => [
    'pcl_depth_edges',
    'pcl_depth_triangles',
  ].every((name) => File(path.join(folder, '$name$suffix')).existsSync());
  return [
    '--tools',
    tools,
    if (!hasPcl(tools) && hasPcl(localBuild)) ...['--pcl-helpers', localBuild],
  ];
}
