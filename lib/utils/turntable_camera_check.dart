import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/colmap_cameras.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';

typedef FrameMatch = (double, double, double, double);

class CameraPair {
  const CameraPair({
    required this.first,
    required this.second,
    required this.tracks,
    required this.p50,
    required this.p90,
    required this.missingFrame,
    required this.matches,
  });

  final int first;
  final int second;
  final int tracks;
  final double? p50;
  final double? p90;
  final bool missingFrame;
  final List<FrameMatch> matches;
}

class CameraPairReport {
  const CameraPairReport(this.pairs);

  factory CameraPairReport.decode(String text, {required int frames}) {
    final json = jsonDecode(text);
    if (json is! Map || json['pairs'] is! List) {
      throw const FormatException('Invalid camera-pair report.');
    }
    final pairs = <CameraPair>[];
    for (final row in json['pairs'] as List) {
      if (row is! Map ||
          row['first'] is! int ||
          row['second'] is! int ||
          row['tracks'] is! int ||
          row['matches'] is! List) {
        throw const FormatException('Invalid camera pair.');
      }
      final first = row['first'] as int;
      final second = row['second'] as int;
      final tracks = row['tracks'] as int;
      if (first < 0 ||
          first >= frames ||
          second < 0 ||
          second >= frames ||
          first == second ||
          tracks < 0) {
        throw const FormatException('Invalid camera-pair indices.');
      }
      final median = _error(row['p50']);
      final p90 = _error(row['p90']);
      if ((median == null) != (p90 == null) || (p90 != null && p90 < median!)) {
        throw const FormatException('Invalid camera-pair metrics.');
      }
      final matches = <FrameMatch>[];
      for (final point in row['matches'] as List) {
        if (point case [num ax, num ay, num bx, num by]
            when [ax, ay, bx, by].every((value) => value >= 0 && value <= 1)) {
          matches.add((
            ax.toDouble(),
            ay.toDouble(),
            bx.toDouble(),
            by.toDouble(),
          ));
        } else {
          throw const FormatException('Invalid camera-pair match.');
        }
      }
      pairs.add(
        CameraPair(
          first: first,
          second: second,
          tracks: tracks,
          p50: median,
          p90: p90,
          missingFrame: row['missing_frame'] == true,
          matches: matches,
        ),
      );
    }
    return CameraPairReport(pairs);
  }

  final List<CameraPair> pairs;

  CameraPair? get worst {
    CameraPair? worst;
    for (final pair in pairs) {
      final p90 = pair.p90;
      if (p90 != null && (worst == null || p90 > worst.p90!)) worst = pair;
    }
    return worst;
  }

  static double? _error(Object? value) {
    if (value == null) return null;
    if (value is! num || !value.isFinite || value < 0) {
      throw const FormatException('Invalid camera-pair error.');
    }
    return value.toDouble();
  }
}

/// A read-only diagnostic. It keeps its child process tied to the tab.
class TurntableCameraCheck {
  Process? _process;
  bool _disposed = false;

  Future<CameraPairReport> run({
    required ColmapCameraModel model,
    required String outputFolder,
    required String? toolDirectory,
    required List<double>? angles,
  }) async {
    final (python, script) = await Isolate.run(
      () => _checkTools(toolDirectory),
    );
    if (_disposed) throw const FormatException('Camera check closed.');
    final process = await Process.start(python, [
      script,
      '--check-camera-pairs',
    ]);
    if (_disposed) {
      process.kill();
      throw const FormatException('Camera check closed.');
    }
    _process = process;
    final output = process.stdout.transform(utf8.decoder).join();
    final errors = process.stderr.transform(utf8.decoder).join();
    try {
      process.stdin.writeln(
        jsonEncode({
          'cameras': [
            for (final pose in model.poses) _input(model, pose, outputFolder),
          ],
          'angles': angles,
        }),
      );
      await process.stdin.close();
      final code = await process.exitCode.timeout(
        const Duration(minutes: 3),
        onTimeout: () {
          process.kill();
          throw const FormatException('Camera check timed out.');
        },
      );
      final text = await output;
      final stderr = await errors;
      if (code != 0) {
        throw FormatException(
          stderr.trim().isEmpty
              ? 'Camera check failed.'
              : 'Camera check failed: ${stderr.trim().split('\n').last}',
        );
      }
      return CameraPairReport.decode(text, frames: model.poses.length);
    } finally {
      process.kill();
      _process = null;
    }
  }

  void dispose() {
    _disposed = true;
    _process?.kill();
  }
}

(String, String) _checkTools(String? tools) {
  final cwd = Directory.current.path;
  final script = findTurntablePosesScript(
    currentDirectory: cwd,
    toolDirectory: tools,
  );
  final python = findRembgPython(
    currentDirectory: cwd,
    toolDirectory: tools,
    windows: Platform.isWindows,
    pathVariable: Platform.environment['PATH'],
    importsRembg: (candidate) {
      try {
        return Process.runSync(candidate, [
              '-c',
              'import cv2, numpy, PIL',
            ]).exitCode ==
            0;
      } on ProcessException {
        return false;
      }
    },
  ).executable;
  if (script == null || python == null) {
    throw const FormatException(
      'Camera check requires the turntable script and Python with OpenCV.',
    );
  }
  return (python, script);
}

File? calibratedCameraFrame(String folder, String name) {
  if (folder.isEmpty) return null;
  final candidate = path.normalize(path.join(folder, name));
  if (!path.isWithin(folder, candidate)) return null;
  final file = File(candidate);
  return file.existsSync() ? file : null;
}

Map<String, Object?> _input(
  ColmapCameraModel model,
  ColmapPose pose,
  String output,
) {
  final camera = model.intrinsics[pose.cameraId];
  if (camera == null ||
      !{'SIMPLE_PINHOLE', 'PINHOLE'}.contains(camera.model) ||
      camera.fx! <= 0 ||
      camera.fy! <= 0) {
    return const {};
  }
  final (cx, cy) = camera.principalPoint!;
  return {
    'image': calibratedCameraFrame(
      path.join(output, 'temp', 'images_scaled'),
      pose.name,
    )?.path,
    'mask': calibratedCameraFrame(
      path.join(output, 'temp', 'image_masks'),
      colmapMaskName(pose.name),
    )?.path,
    'size': [camera.width, camera.height],
    'calibration': [camera.fx, camera.fy, cx, cy],
    'rotation': pose.rotation,
    'center': pose.center,
  };
}
