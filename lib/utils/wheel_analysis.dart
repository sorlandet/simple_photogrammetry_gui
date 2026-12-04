import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';

const wheelAnalysisEntry = 'turntable_wheel_analysis.py';
const wheelAnalysisModules = [
  'turntable_rim_profile.py',
  'turntable_spoke_symmetry.py',
  'turntable_holdout.py',
  'turntable_colmap_features.py',
  'turntable_free_space.py',
];

enum WheelAnalysis {
  rim('profile.png'),
  spokes('symmetry.png');

  const WheelAnalysis(this.preview);
  final String preview;

  String? directory(String project) {
    if (project.isEmpty) return null;
    final cloud = denseCloudFile(project).statSync();
    if (cloud.type != FileSystemEntityType.file || cloud.size <= 0) return null;
    final generation = '${cloud.modified.microsecondsSinceEpoch}-${cloud.size}';
    return path.join(project, 'temp', 'wheel_analysis', generation, name);
  }

  Map<String, dynamic>? report(String directory) {
    try {
      final result = jsonDecode(
        File(path.join(directory, 'report.json')).readAsStringSync(),
      );
      return result is Map<String, dynamic> ? result : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }
}
