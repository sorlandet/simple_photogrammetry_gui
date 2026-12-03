import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as raster;
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/tool_directory.dart';

/// Shown when Select Video is set to a turntable. The ordinary video choice
/// keeps [cameraMovementHint] from video_frames.dart.
const turntableHint =
    'The object spins and the camera stays in one place. The background is cut out of every frame.';

/// COLMAP looks for this name beside ImageReader.mask_path. Black pixels are
/// ignored. The extra `.png` is required even when the photo is already a PNG.
String colmapMaskName(String imageName) => '$imageName.png';

const openMvsMasksFolderName = 'openmvs_masks';

String openMvsMaskName(String imageName) =>
    '${path.basenameWithoutExtension(imageName)}.mask.png';

/// COLMAP interpolates the masks when undistorting and can save them as JPEG.
/// OpenMVS needs a discrete label of 0 for every background pixel.
void writeOpenMvsMasks(String source, String destination, List<String> names) {
  for (final name in names) {
    final file = File(path.join(source, name));
    final decoded = raster.decodeImage(file.readAsBytesSync());
    if (decoded == null) throw FormatException('Could not read mask for $name');
    // luminanceThreshold reads RGB channels. A grayscale PNG has only one.
    final rgb = decoded.convert(format: raster.Format.uint8, numChannels: 3);
    final binary = raster.luminanceThreshold(rgb).convert(numChannels: 1);
    if (!binary.any((pixel) => pixel.r != 0)) {
      throw FormatException('The mask for $name has no foreground');
    }
    File(path.join(destination, openMvsMaskName(name)))
        .writeAsBytesSync(raster.encodePng(binary));
  }
}

class MaskProgress {
  const MaskProgress(this.done, this.total);

  final int done;
  final int total;
}

/// OpenMVS drops a neighbor whose score is under 2, and a glossy turntable
/// scores under that, so most frames never get a depth map. These lines name
/// the frames beside each photo on the turn. OpenMVS then gives them a score
/// high enough to keep.
List<String> turntableNeighborLines(List<int> sceneBytes) {
  final names = <String>[];
  final seen = <String>{};
  final paths = RegExp(r'dense/images/(frame_\d+\.\w+)')
      .allMatches(String.fromCharCodes(sceneBytes));
  for (final match in paths) {
    final name = match.group(1)!;
    if (seen.add(name)) names.add(name);
  }
  if (names.length < 2) return const [];
  final frameNumber = RegExp(r'frame_(\d+)');
  final order = [...names];
  order.sort((a, b) {
    final an = int.parse(frameNumber.firstMatch(a)!.group(1)!);
    final bn = int.parse(frameNumber.firstMatch(b)!.group(1)!);
    return an.compareTo(bn);
  });
  final idOf = {for (var i = 0; i < names.length; i++) names[i]: i};
  final around = [for (final name in order) idOf[name]!];
  final count = around.length;
  final lines = <String>[];
  for (var place = 0; place < count; place++) {
    final neighbors = <int>[];
    void add(int id) {
      if (id == around[place] ||
          neighbors.contains(id) ||
          neighbors.length >= 8) {
        return;
      }
      neighbors.add(id);
    }

    for (var step = 1; step <= 4; step++) {
      add(around[(place - step + count) % count]);
      add(around[(place + step) % count]);
    }
    lines.add('${around[place]} ${neighbors.join(' ')}');
  }
  return lines;
}

/// A line the mask script prints as it finishes each photo.
MaskProgress? parseMaskProgress(String line) {
  final match = RegExp(r'^progress (\d+) (\d+)$').firstMatch(line.trim());
  if (match == null) return null;
  final done = int.parse(match.group(1)!);
  final total = int.parse(match.group(2)!);
  if (done < 1 || total < 1 || done > total) return null;
  return MaskProgress(done, total);
}

List<String> turntableMaskArguments({
  required String script,
  required String model,
  required String images,
  required String masks,
}) => [script, '--model', model, '--images', images, '--masks', masks];

/// Places a weight file might already be, first choice first.
List<String> briaModelCandidates({
  String? toolDirectory,
  String? currentDirectory,
  String? home,
}) {
  final places = <String>[];
  void add(String? file) {
    if (file == null || file.isEmpty) return;
    places.add(file);
  }

  if (toolDirectory != null && toolDirectory.isNotEmpty) {
    add(path.join(toolDirectory, 'bria-rmbg.onnx'));
  }
  if (currentDirectory != null && currentDirectory.isNotEmpty) {
    add(path.join(currentDirectory, 'models', 'bria-rmbg', 'bria-rmbg.onnx'));
  }
  if (home != null && home.isNotEmpty) {
    add(path.join(home, '.rembg', 'models', 'bria-rmbg', 'bria-rmbg.onnx'));
  }
  return places;
}

String? findBriaModel({
  String? toolDirectory,
  String? currentDirectory,
  String? home,
  bool Function(String path)? exists,
}) {
  final present = exists ?? pathExists;
  for (final candidate in briaModelCandidates(
    toolDirectory: toolDirectory,
    currentDirectory: currentDirectory,
    home: home,
  )) {
    if (present(candidate)) return candidate;
  }
  return null;
}

String missingBriaModelMessage({
  String? toolDirectory,
  String? currentDirectory,
  String? home,
}) {
  final places = briaModelCandidates(
    toolDirectory: toolDirectory,
    currentDirectory: currentDirectory,
    home: home,
  );
  return 'BRIA RMBG-2.0 weights were not found.\nLooked in:\n${places.join('\n')}';
}

String rembgVenvPython({required bool windows}) => windows
    ? path.join('rembg-venv', 'Scripts', 'python.exe')
    : path.join('rembg-venv', 'bin', 'python');

String projectVenvPython({required bool windows}) => windows
    ? path.join('.venv', 'Scripts', 'python.exe')
    : path.join('.venv', 'bin', 'python');

class RembgPython {
  const RembgPython({this.executable, required this.looked});

  final String? executable;
  final List<String> looked;
}

/// A Python that can import rembg. The tools folder is checked before PATH.
RembgPython findRembgPython({
  required bool windows,
  String? toolDirectory,
  String? currentDirectory,
  String? pathVariable,
  bool Function(String path)? exists,
  bool Function(String python)? importsRembg,
}) {
  final present = exists ?? pathExists;
  final imports = importsRembg ?? pythonImportsRembg;
  final looked = <String>[];
  String? found;

  void consider(String? candidate) {
    if (found != null || candidate == null || candidate.isEmpty) return;
    looked.add(candidate);
    if (present(candidate) && imports(candidate)) found = candidate;
  }

  if (toolDirectory != null && toolDirectory.isNotEmpty) {
    consider(path.join(toolDirectory, rembgVenvPython(windows: windows)));
  }
  if (currentDirectory != null && currentDirectory.isNotEmpty) {
    consider(path.join(currentDirectory, projectVenvPython(windows: windows)));
  }
  consider(
    _pythonOnPath(
      windows: windows,
      pathVariable: pathVariable,
      exists: present,
    ),
  );
  return RembgPython(executable: found, looked: looked);
}

String? _pythonOnPath({
  required bool windows,
  String? pathVariable,
  required bool Function(String path) exists,
}) {
  if (pathVariable == null || pathVariable.isEmpty) return null;
  final names = windows ? ['python.exe', 'python3.exe'] : ['python3'];
  final separator = windows ? ';' : ':';
  for (final entry in pathVariable.split(separator)) {
    final directory = entry.trim();
    if (directory.isEmpty) continue;
    for (final name in names) {
      final candidate = path.join(directory, name);
      if (exists(candidate)) return candidate;
    }
  }
  return null;
}

bool pythonImportsRembg(String python) {
  try {
    final result = Process.runSync(
      python,
      ['-c', 'import rembg'],
      stdoutEncoding: null,
      stderrEncoding: null,
    );
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}

String missingRembgMessage(List<String> looked) {
  final places = looked.isEmpty ? ['a Python with rembg'] : looked;
  return 'rembg was not found.\nLooked in:\n${places.join('\n')}';
}

/// The mask script ships with the source tree. A built app looks beside the tools.
String? findTurntableScript({
  String? currentDirectory,
  String? toolDirectory,
  bool Function(String path)? exists,
}) {
  final present = exists ?? pathExists;
  final candidates = <String>[
    if (currentDirectory != null && currentDirectory.isNotEmpty)
      path.join(currentDirectory, 'python', 'turntable_masks.py'),
    if (toolDirectory != null && toolDirectory.isNotEmpty)
      path.join(toolDirectory, 'turntable_masks.py'),
  ];
  for (final candidate in candidates) {
    if (present(candidate)) return candidate;
  }
  return null;
}

String? findTurntablePosesScript({
  String? currentDirectory,
  String? toolDirectory,
  bool Function(String path)? exists,
}) {
  final present = exists ?? pathExists;
  final candidates = <String>[
    if (currentDirectory != null && currentDirectory.isNotEmpty)
      path.join(currentDirectory, 'python', 'turntable_poses.py'),
    if (toolDirectory != null && toolDirectory.isNotEmpty)
      path.join(toolDirectory, 'turntable_poses.py'),
  ];
  for (final candidate in candidates) {
    if (present(candidate)) return candidate;
  }
  return null;
}

const turntableFrameCounts = {3: 120, 4: 90, 5: 72, 10: 36};
const turntableCaptureFileName = 'turntable_capture.json';

class TurnAnalysis {
  const TurnAnalysis({
    required this.turnDegrees,
    required this.periodSeconds,
    required this.tiltDegrees,
    required this.rollDegrees,
    required this.selections,
    required this.frameAnglesDegrees,
  });

  final double turnDegrees;
  final double? periodSeconds;
  final double tiltDegrees;
  final double rollDegrees;
  final Map<int, List<int>> selections;
  final List<double> frameAnglesDegrees;
}

TurnAnalysis? parseTurnAnalysis(String text) {
  final Object? report;
  try {
    report = jsonDecode(text);
  } on FormatException {
    return null;
  }
  if (report is! Map<String, dynamic>) return null;
  final turn = report['turn_degrees'];
  final period = report['period_seconds'];
  final tilt = report['tilt_degrees'];
  final roll = report['roll_degrees'];
  final frames = report['selections'];
  final angles = report['frame_angles_degrees'];
  if (turn is! num ||
      !turn.isFinite ||
      (period != null && (period is! num || !period.isFinite || period <= 0)) ||
      tilt is! num ||
      !tilt.isFinite ||
      roll is! num ||
      !roll.isFinite ||
      frames is! Map<String, dynamic> ||
      angles is! List) {
    return null;
  }
  final frameAngles = angles
      .whereType<num>()
      .map((angle) => angle.toDouble())
      .toList();
  if (frameAngles.length != angles.length ||
      frameAngles.any((angle) => !angle.isFinite)) {
    return null;
  }
  final selections = <int, List<int>>{};
  for (final entry in turntableFrameCounts.entries) {
    final indexes = frames['${entry.key}'];
    if (indexes == null || (indexes is List && indexes.isEmpty)) continue;
    if (indexes is! List || indexes.length != entry.value) return null;
    final selection = <int>[];
    for (final index in indexes) {
      if (index is! int ||
          index < 0 ||
          index >= frameAngles.length ||
          (selection.isNotEmpty && index <= selection.last)) {
        return null;
      }
      selection.add(index);
    }
    selections[entry.key] = selection;
  }
  return TurnAnalysis(
    turnDegrees: turn.toDouble(),
    periodSeconds: (period as num?)?.toDouble(),
    tiltDegrees: tilt.toDouble(),
    rollDegrees: roll.toDouble(),
    selections: selections,
    frameAnglesDegrees: frameAngles,
  );
}

List<String> turntablePoseArguments({
  required String script,
  required String images,
  required String masks,
  required String output,
  String? capture,
}) => [
  script,
  '--images',
  images,
  '--masks',
  masks,
  '--output',
  output,
  if (capture != null) ...['--capture', capture],
];

String missingTurntableScriptMessage({
  String? currentDirectory,
  String? toolDirectory,
}) {
  final places = <String>[
    if (currentDirectory != null && currentDirectory.isNotEmpty)
      path.join(currentDirectory, 'python', 'turntable_masks.py'),
    if (toolDirectory != null && toolDirectory.isNotEmpty)
      path.join(toolDirectory, 'turntable_masks.py'),
  ];
  return 'The turntable mask script was not found.\nLooked in:\n${places.join('\n')}';
}

/// Every photo has a non-empty COLMAP mask. An empty folder does not.
bool masksCoverPhotos(String imagesDirectory, String masksDirectory) {
  final names = photoNamesIn(imagesDirectory).toList();
  if (names.isEmpty) return false;
  for (final name in names) {
    final mask = File(path.join(masksDirectory, colmapMaskName(name)));
    if (!mask.existsSync() || mask.lengthSync() == 0) return false;
  }
  return true;
}
