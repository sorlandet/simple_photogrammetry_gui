import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/project_actions.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';
import 'package:simple_photogrammetry_gui/utils/video_frames.dart';

const _videoImportFileName = 'video_import.json';

class ProjectVideo {
  const ProjectVideo({
    required this.name,
    this.videoPath,
    this.analysis,
    this.reanalyzed = false,
    this.tiltDegrees,
    this.rollDegrees,
    this.frames,
    this.stepDegrees,
    this.durationSeconds,
    this.extractionFps,
  });

  final String name;
  final String? videoPath;
  final TurnAnalysis? analysis;
  final bool reanalyzed;
  final double? tiltDegrees;
  final double? rollDegrees;
  final int? frames;
  final int? stepDegrees;
  final double? durationSeconds;
  final double? extractionFps;
}

ProjectVideo? readProjectVideo(String projectPath) {
  if (projectPath.isEmpty) return null;
  final imported = _readMap(path.join(projectPath, _videoImportFileName));
  final capture = _readMap(path.join(projectPath, turntableCaptureFileName));
  final description = readProjectDescription(projectPath);
  final video = imported?['video'];
  final videoPath = video is String && isVideoName(video) ? video : null;
  if (videoPath == null && capture == null && !isVideoName(description)) {
    return null;
  }

  final report = imported?['analysis'];
  final analysis = report == null
      ? null
      : parseTurnAnalysis(jsonEncode(report));
  final savedAngles = capture?['angles_degrees'];
  final savedCount = savedAngles is List && savedAngles.isNotEmpty
      ? savedAngles.length
      : null;
  final frames = imported?['frames'];
  final step = imported?['step_degrees'];
  final savedStep = turntableFrameCounts.entries
      .where((entry) => entry.value == savedCount)
      .firstOrNull
      ?.key;

  return ProjectVideo(
    name: videoPath != null
        ? path.basename(videoPath)
        : isVideoName(description)
        ? path.basename(description)
        : 'Turntable video',
    videoPath: videoPath,
    analysis: analysis,
    reanalyzed: imported?['reanalyzed'] == true,
    tiltDegrees: _number(capture?['tilt_degrees']) ?? analysis?.tiltDegrees,
    rollDegrees: _number(capture?['roll_degrees']) ?? analysis?.rollDegrees,
    frames: frames is int && frames > 0 ? frames : savedCount,
    stepDegrees: step is int && turntableFrameCounts.containsKey(step)
        ? step
        : savedStep,
    durationSeconds: _number(imported?['duration_seconds']),
    extractionFps: _number(imported?['extraction_fps']),
  );
}

Future<void> writeProjectVideo(
  String projectPath, {
  required String videoPath,
  required int frames,
  int? stepDegrees,
  String? analysisJson,
  double? durationSeconds,
  double? extractionFps,
}) async {
  final target = path.join(projectPath, _videoImportFileName);
  final partial = File('$target.partial');
  await partial.writeAsString(
    jsonEncode({
      'video': videoPath,
      'frames': frames,
      if (stepDegrees != null) 'step_degrees': stepDegrees,
      if (analysisJson != null) 'analysis': jsonDecode(analysisJson),
      if (durationSeconds != null) 'duration_seconds': durationSeconds,
      if (extractionFps != null) 'extraction_fps': extractionFps,
    }),
    flush: true,
  );
  await partial.rename(target);
}

double? _number(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

Map<String, dynamic>? _readMap(String path) {
  try {
    final result = jsonDecode(File(path).readAsStringSync());
    return result is Map<String, dynamic> ? result : null;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}
