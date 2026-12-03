import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/new_project.dart';
import 'package:simple_photogrammetry_gui/utils/tool_directory.dart';

const videoExtensions = {'.mp4', '.mov'};

/// Shown in the video dialog. A turntable filmed from one spot does not
/// reconstruct, because the camera never moved.
const cameraMovementHint =
    'Move the camera around a still object. A spinning object filmed from one spot cannot be reconstructed.';

bool isVideoName(String name) =>
    videoExtensions.contains(path.extension(name).toLowerCase());

/// The project folder name for a video. The extension is not part of the
/// name. An empty result becomes "Video".
String projectNameFromVideo(String videoPath) {
  final name = projectNameFromText(path.basenameWithoutExtension(videoPath));
  return name.isEmpty ? 'Video' : name;
}

/// Frames per second for the extractor. A target count needs the video
/// length. Zero and negative numbers are refused.
double? extractionFps({
  required bool perSecond,
  required double framesPerSecond,
  required int targetCount,
  required double? durationSeconds,
}) {
  if (perSecond) {
    if (!framesPerSecond.isFinite || framesPerSecond <= 0) return null;
    return framesPerSecond;
  }
  if (targetCount <= 0 ||
      durationSeconds == null ||
      !durationSeconds.isFinite ||
      durationSeconds <= 0) {
    return null;
  }
  return targetCount / durationSeconds;
}

/// `Duration: HH:MM:SS.xx` from `ffmpeg -i`. That command exits non-zero.
double? parseFfmpegDuration(String text) {
  final match = RegExp(r'Duration:\s*(\d+):(\d\d):(\d\d(?:\.\d+)?)')
      .firstMatch(text);
  if (match == null) return null;
  final hours = int.parse(match.group(1)!);
  final minutes = int.parse(match.group(2)!);
  final seconds = double.parse(match.group(3)!);
  return hours * 3600 + minutes * 60 + seconds;
}

double? _clockSeconds(String value) {
  final match = RegExp(r'^(\d+):(\d\d):(\d\d(?:\.\d+)?)$')
      .firstMatch(value.trim());
  if (match == null) return null;
  final hours = int.parse(match.group(1)!);
  final minutes = int.parse(match.group(2)!);
  final seconds = double.parse(match.group(3)!);
  return hours * 3600 + minutes * 60 + seconds;
}

/// One block of `ffmpeg -progress`. `out_time_ms` is microseconds; the name
/// is older than the unit.
class FfmpegProgress {
  double? seconds;
  int? frames;
  bool ended = false;
  bool _clock = false;

  void addLine(String line) {
    final separator = line.indexOf('=');
    if (separator <= 0) return;
    final key = line.substring(0, separator).trim();
    final value = line.substring(separator + 1).trim();
    if (key == 'out_time') {
      final clock = _clockSeconds(value);
      if (clock != null) {
        seconds = clock;
        _clock = true;
      }
      return;
    }
    if (key == 'out_time_us' || key == 'out_time_ms') {
      if (_clock) return;
      final micros = int.tryParse(value);
      if (micros != null) seconds = micros / 1000000;
      return;
    }
    if (key == 'frame') {
      final count = int.tryParse(value);
      if (count != null) frames = count;
      return;
    }
    if (key == 'progress' && value == 'end') ended = true;
  }
}

/// 0 to 1 while the video length is known. The end marker is the whole video.
double? extractionFraction({
  required double? outSeconds,
  required double? durationSeconds,
  required bool ended,
}) {
  if (ended) return 1;
  if (outSeconds == null ||
      durationSeconds == null ||
      !durationSeconds.isFinite ||
      durationSeconds <= 0) {
    return null;
  }
  final fraction = outSeconds / durationSeconds;
  if (fraction < 0) return 0;
  if (fraction > 1) return 1;
  return fraction;
}

String extractionStatus({double? fraction, int frames = 0}) {
  if (fraction != null) {
    final percent = (fraction * 100).round().clamp(0, 100);
    return 'Extracting frames… $percent%';
  }
  if (frames > 0) return 'Extracting frames… $frames';
  return 'Extracting frames…';
}

/// A short decimal ffmpeg accepts. Whole numbers stay whole.
String formatFps(double fps) {
  if (!fps.isFinite || fps <= 0) {
    throw ArgumentError.value(fps, 'fps', 'must be positive');
  }
  final whole = fps.roundToDouble();
  if ((fps - whole).abs() < 1e-9) return whole.toInt().toString();
  var text = fps.toStringAsFixed(6);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  return text;
}

/// Arguments for one video. Rotation metadata is left on, so a portrait
/// iPhone video stays portrait. The executable is not included.
List<String> ffmpegExtractArguments({
  required String videoPath,
  required double framesPerSecond,
  required String outputPattern,
}) => [
  '-hide_banner',
  '-nostdin',
  '-nostats',
  '-i',
  videoPath,
  '-vf',
  'fps=${formatFps(framesPerSecond)}',
  '-q:v',
  '2',
  '-progress',
  'pipe:1',
  outputPattern,
];

class FfmpegSearch {
  const FfmpegSearch({this.executable, required this.looked});

  final String? executable;
  final List<String> looked;
}

String ffmpegFileName({required bool windows}) =>
    windows ? 'ffmpeg.exe' : 'ffmpeg';

/// Directories named in the missing-tool message.
List<String> ffmpegSearchPlaces({required bool macOS, String? toolDirectory}) {
  return [
    if (toolDirectory != null && toolDirectory.isNotEmpty)
      toolDirectory
    else
      'the tools folder',
    if (macOS) '/opt/homebrew/bin',
    if (macOS) '/usr/local/bin',
    'PATH',
  ];
}

String missingFfmpegMessage({required bool macOS, String? toolDirectory}) {
  final places = ffmpegSearchPlaces(macOS: macOS, toolDirectory: toolDirectory);
  return 'FFmpeg was not found.\nLooked in:\n${places.join('\n')}';
}

/// Finds ffmpeg without asking the shell. A Finder-launched Mac app does not
/// have Homebrew on PATH, so those directories are checked on their own.
FfmpegSearch findFfmpeg({
  required bool macOS,
  required bool windows,
  String? toolDirectory,
  String? pathVariable,
  bool Function(String path)? exists,
}) {
  final present = exists ?? pathExists;
  final name = ffmpegFileName(windows: windows);
  final looked = <String>[];
  String? found;

  void consider(String? directory) {
    if (found != null || directory == null || directory.isEmpty) return;
    final candidate = path.join(directory, name);
    looked.add(candidate);
    if (present(candidate)) found = candidate;
  }

  consider(toolDirectory);
  if (macOS) {
    consider('/opt/homebrew/bin');
    consider('/usr/local/bin');
  }
  final separator = windows ? ';' : ':';
  if (pathVariable != null && pathVariable.isNotEmpty) {
    for (final entry in pathVariable.split(separator)) {
      consider(entry.trim());
    }
  }
  return FfmpegSearch(executable: found, looked: looked);
}

/// Reads the length. A non-zero exit is normal for `ffmpeg -i` and is not a
/// missing tool.
Future<double?> probeVideoDuration(String ffmpeg, String videoPath) async {
  final process = await Process.start(ffmpeg, [
    '-hide_banner',
    '-nostdin',
    '-i',
    videoPath,
  ]);
  final stderr = process.stderr.transform(utf8.decoder).join();
  await process.stdout.drain<void>();
  await process.exitCode;
  return parseFfmpegDuration(await stderr);
}

class FrameExtraction {
  const FrameExtraction({
    required this.frames,
    required this.stopped,
    this.error,
  });

  final int frames;
  final bool stopped;
  final String? error;
}

int _jpegCount(String directory) {
  final dir = Directory(directory);
  if (!dir.existsSync()) return 0;
  var count = 0;
  for (final entity in dir.listSync(followLinks: false)) {
    if (entity is File && entity.path.toLowerCase().endsWith('.jpg')) {
      count++;
    }
  }
  return count;
}

void _kill(Process process) {
  try {
    process.kill(ProcessSignal.sigkill);
  } catch (_) {}
}

/// Writes `frame_0001.jpg` and the rest into [imagesDirectory]. [register]
/// receives the process so Stop can kill it. A stop leaves the frames written
/// so far and does not report an error.
Future<FrameExtraction> extractFrames({
  required String ffmpeg,
  required String videoPath,
  required String imagesDirectory,
  required double framesPerSecond,
  double? durationSeconds,
  bool Function()? shouldStop,
  void Function(Process process)? register,
  void Function(Process process)? unregister,
  void Function(double? fraction, int frames)? onProgress,
}) async {
  final stop = shouldStop ?? (() => false);
  if (stop()) {
    return const FrameExtraction(frames: 0, stopped: true);
  }
  await Directory(imagesDirectory).create(recursive: true);
  final pattern = path.join(imagesDirectory, 'frame_%04d.jpg');
  final Process process;
  try {
    process = await Process.start(
      ffmpeg,
      ffmpegExtractArguments(
        videoPath: videoPath,
        framesPerSecond: framesPerSecond,
        outputPattern: pattern,
      ),
    );
  } catch (_) {
    return const FrameExtraction(
      frames: 0,
      stopped: false,
      error: 'FFmpeg could not be started',
    );
  }
  register?.call(process);
  try {
    if (stop()) {
      _kill(process);
      try {
        await process.exitCode.timeout(const Duration(seconds: 5));
      } catch (_) {}
      return FrameExtraction(
        frames: _jpegCount(imagesDirectory),
        stopped: true,
      );
    }
    final stderr = process.stderr.transform(utf8.decoder).join();
    final progress = FfmpegProgress();
    try {
      await for (final line
          in process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (stop()) {
          _kill(process);
          break;
        }
        progress.addLine(line);
        final written = _jpegCount(imagesDirectory);
        onProgress?.call(
          extractionFraction(
            outSeconds: progress.seconds,
            durationSeconds: durationSeconds,
            ended: progress.ended,
          ),
          written > 0 ? written : progress.frames ?? 0,
        );
      }
    } catch (_) {
      if (!stop()) rethrow;
      _kill(process);
    }
    if (stop()) _kill(process);
    try {
      await stderr.timeout(const Duration(seconds: 2));
    } catch (_) {}
    int code;
    try {
      code = await process.exitCode.timeout(const Duration(minutes: 2));
    } on TimeoutException {
      _kill(process);
      final frames = _jpegCount(imagesDirectory);
      if (stop()) return FrameExtraction(frames: frames, stopped: true);
      return FrameExtraction(
        frames: frames,
        stopped: false,
        error: 'FFmpeg did not finish',
      );
    }
    final frames = _jpegCount(imagesDirectory);
    if (stop()) return FrameExtraction(frames: frames, stopped: true);
    if (code != 0 || frames == 0) {
      return FrameExtraction(
        frames: frames,
        stopped: false,
        error: frames == 0
            ? 'FFmpeg could not read the video'
            : 'FFmpeg stopped before the video ended',
      );
    }
    onProgress?.call(1, frames);
    return FrameExtraction(frames: frames, stopped: false);
  } finally {
    unregister?.call(process);
  }
}
