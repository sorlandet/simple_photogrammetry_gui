import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Saved next to the job's results. A crash leaves the previous file in place,
/// because the new one is written under another name and then renamed over it.
const jobFileName = 'job.json';

const jobPrepare = 'prepare';
const jobExtract = 'extract';
const jobMatch = 'match';
const jobAlign = 'align';
const jobUndistort = 'undistort';
const jobConvertTxt = 'convertTxt';
const jobConvertNvm = 'convertNvm';
const jobOpenmvs = 'openmvs';
const jobDense = 'dense';
const jobMesh = 'mesh';
const jobTrim = 'trim';
const jobDecimate = 'decimate';
const jobTexture = 'texture';
const jobTrain = 'train';

const photoExtensions = {'.png', '.jpg', '.jpeg', '.webp', '.heic', '.bmp'};

/// Steps in the order the pipeline runs them. Poisson meshing trims and
/// decimates; OpenMVS meshing does not.
List<String> jobSteps({
  required bool splat,
  required String meshing,
  bool turntable = false,
}) {
  if (splat) {
    return [jobPrepare, jobExtract, jobMatch, jobAlign, jobTrain];
  }
  final steps = [
    jobPrepare,
    if (!turntable) ...[jobExtract, jobMatch],
    jobAlign,
    jobUndistort,
    jobConvertTxt,
    jobConvertNvm,
    jobOpenmvs,
    jobDense,
    jobMesh,
  ];
  if (meshing == 'poissonrecon') {
    steps.addAll([jobTrim, jobDecimate]);
  }
  steps.add(jobTexture);
  return steps;
}

String stepTitle(String step) {
  switch (step) {
    case jobPrepare:
      return 'preparing the photos';
    case jobExtract:
      return 'feature extraction';
    case jobMatch:
      return 'feature matching';
    case jobAlign:
      return 'camera alignment';
    case jobUndistort:
      return 'undistorting the photos';
    case jobConvertTxt:
    case jobConvertNvm:
    case jobOpenmvs:
      return 'converting the project';
    case jobDense:
      return 'dense reconstruction';
    case jobMesh:
    case jobTrim:
    case jobDecimate:
      return 'building the mesh';
    case jobTexture:
      return 'texturing';
    case jobTrain:
      return 'splat training';
    default:
      return step;
  }
}

class JobRecord {
  const JobRecord({
    required this.images,
    required this.splat,
    required this.quality,
    required this.matching,
    required this.overlap,
    required this.meshing,
    required this.splatSteps,
    this.singleCamera = false,
    this.turntable = false,
    this.completed,
    this.failed,
  });

  final String images;
  final bool splat;
  final int quality;
  final String matching;
  final String overlap;
  final String meshing;
  final String splatSteps;

  /// One camera model for every frame. A video sets this. A photo folder does not.
  final bool singleCamera;

  /// The object spins in front of a fixed camera. The job masks the background.
  final bool turntable;

  bool get usesTurntablePoses => turntable && !splat;

  List<String> get steps =>
      jobSteps(splat: splat, meshing: meshing, turntable: turntable);

  /// Last step that finished. Every step before it finished too.
  final String? completed;

  /// Step id that failed. Null when the app quit or crashed instead.
  final String? failed;

  JobRecord copyWith({
    String? completed,
    String? failed,
    bool clearFailed = false,
  }) {
    return JobRecord(
      images: images,
      splat: splat,
      quality: quality,
      matching: matching,
      overlap: overlap,
      meshing: meshing,
      splatSteps: splatSteps,
      singleCamera: singleCamera,
      turntable: turntable,
      completed: completed ?? this.completed,
      failed: clearFailed ? null : failed ?? this.failed,
    );
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'images': images,
    'splat': splat,
    'quality': quality,
    'matching': matching,
    'overlap': overlap,
    'meshing': meshing,
    'splatSteps': splatSteps,
    'singleCamera': singleCamera,
    'turntable': turntable,
    'completed': completed,
    'failed': failed,
  };

  static JobRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final images = json['images'];
    final splat = json['splat'];
    final quality = json['quality'];
    final matching = json['matching'];
    final overlap = json['overlap'];
    final meshing = json['meshing'];
    final splatSteps = json['splatSteps'];
    if (images is! String ||
        splat is! bool ||
        quality is! int ||
        matching is! String ||
        overlap is! String ||
        meshing is! String ||
        splatSteps is! String) {
      return null;
    }
    final completed = json['completed'];
    final failed = json['failed'];
    if (completed is! String?) return null;
    if (failed is! String?) return null;
    return JobRecord(
      images: images,
      splat: splat,
      quality: quality,
      matching: matching,
      overlap: overlap,
      meshing: meshing,
      splatSteps: splatSteps,
      singleCamera: json['singleCamera'] == true,
      turntable: json['turntable'] == true,
      completed: completed,
      failed: failed,
    );
  }
}

bool isPhotoName(String name) =>
    photoExtensions.contains(path.extension(name).toLowerCase());

/// The name the pipeline gives a photo after it replaces spaces.
String preparedPhotoName(String name) => name.replaceAll(' ', '_');

/// The name without its extension. The resizer writes a PNG for a JPEG, so
/// the extension is not part of the match.
String preparedPhotoStem(String name) =>
    path.basenameWithoutExtension(preparedPhotoName(path.basename(name)));

/// True when every source photo has a non-empty copy. A shorter list, or a
/// file that was still being written, is not complete.
bool copiedPhotosComplete(
  Iterable<String> sourceNames,
  Map<String, int> scaledBytes,
) {
  final expected = [
    for (final name in sourceNames)
      if (isPhotoName(name)) preparedPhotoStem(name),
  ];
  if (expected.isEmpty) return false;
  final sizes = <String, int>{};
  for (final entry in scaledBytes.entries) {
    if (!isPhotoName(entry.key) || entry.value <= 0) continue;
    sizes[path.basenameWithoutExtension(entry.key)] = entry.value;
  }
  for (final stem in expected) {
    if (!sizes.containsKey(stem)) return false;
  }
  return true;
}

List<String> photoNamesIn(String directory) {
  final dir = Directory(directory);
  if (!dir.existsSync()) return const [];
  return [
    for (final entity in dir.listSync(followLinks: false))
      if (entity is File && isPhotoName(entity.path))
        path.basename(entity.path),
  ];
}

Map<String, int> photoSizesIn(String directory) {
  final dir = Directory(directory);
  if (!dir.existsSync()) return const {};
  return {
    for (final entity in dir.listSync(followLinks: false))
      if (entity is File && isPhotoName(entity.path))
        path.basename(entity.path): entity.lengthSync(),
  };
}

File? cameraModelImagesFile(String outputPath, JobRecord record) {
  final Directory model = Directory(
    record.splat
        ? path.join(outputPath, 'temp', 'images_scaled', '0')
        : path.join(outputPath, 'temp', 'sparse', '0'),
  );
  final binaryImages = File(path.join(model.path, 'images.bin'));
  if (!record.usesTurntablePoses) {
    return binaryImages.existsSync() ? binaryImages : null;
  }
  for (final extension in ['bin', 'txt']) {
    final complete = ['cameras', 'images', 'points3D'].every((name) {
      final stat = File(path.join(model.path, '$name.$extension')).statSync();
      return stat.type == FileSystemEntityType.file && stat.size > 0;
    });
    if (complete) return File(path.join(model.path, 'images.$extension'));
  }
  return null;
}

bool jobOutputReady(String outputPath, JobRecord record, String step) {
  bool has(String relative) =>
      File(path.join(outputPath, relative)).existsSync();

  switch (step) {
    case jobPrepare:
      return copiedPhotosComplete(
        photoNamesIn(record.images),
        photoSizesIn(path.join(outputPath, 'temp', 'images_scaled')),
      );
    case jobExtract:
    case jobMatch:
      return has('temp/database.db');
    case jobAlign:
      return cameraModelImagesFile(outputPath, record) != null;
    case jobUndistort:
      return has('temp/dense/sparse/images.bin');
    case jobConvertTxt:
      return has('temp/dense/sparse/images.txt');
    case jobConvertNvm:
      return has('temp/images_scaled/project.nvm');
    case jobOpenmvs:
      return has('temp/model_colmap.mvs');
    case jobDense:
      if (!has('temp/model_dense.mvs')) return false;
      if (record.meshing != 'poissonrecon') return true;
      final cloud = File(path.join(outputPath, 'temp', 'model_dense.ply'))
          .statSync();
      return cloud.type == FileSystemEntityType.file && cloud.size > 0;
    case jobMesh:
      return record.meshing == 'poissonrecon'
          ? has('temp/model_surface.ply')
          : has('temp/model_surface.mvs');
    case jobTrim:
      return has('temp/model_surface_cleaned.ply');
    case jobDecimate:
      return has('temp/model_surface_decimated.ply');
    case jobTexture:
      return has('textured.obj');
    case jobTrain:
      return has('export_${record.splatSteps}.ply');
    default:
      return false;
  }
}

/// The first step to run. A marked step whose files are missing or incomplete
/// is run again, and so is everything after it.
String? firstStepToRun(
  JobRecord record, {
  required bool Function(String step) outputsComplete,
}) {
  final steps = record.steps;
  final completed =
      record.usesTurntablePoses &&
          (record.completed == jobExtract || record.completed == jobMatch)
      ? jobPrepare
      : record.completed;
  final doneIndex = completed == null ? -1 : steps.indexOf(completed);
  for (var i = 0; i < steps.length; i++) {
    final step = steps[i];
    if (i > doneIndex || !outputsComplete(step)) return step;
  }
  return null;
}

String? nextJobStep(String outputPath, JobRecord record) => firstStepToRun(
  record,
  outputsComplete: (step) => jobOutputReady(outputPath, record, step),
);

/// The job to offer when Start is pressed, or null when there is nothing to resume.
JobRecord? resumableJobAt(String outputPath) {
  final record = readJobFile(File(path.join(outputPath, jobFileName)));
  if (record == null) return null;
  if (nextJobStep(outputPath, record) == null) return null;
  return record;
}

String resumeActionLabel(JobRecord record) =>
    record.failed == null ? 'Resume' : 'Retry from the failed step';

String resumePrompt(JobRecord record, String nextStep) {
  final where = stepTitle(nextStep);
  final folder = path.basename(record.images);
  final verb = record.failed == null ? 'stopped' : 'failed';
  return 'It $verb during $where. The photos are in $folder.';
}

JobRecord? readJobFile(File file) {
  if (!file.existsSync()) return null;
  try {
    return JobRecord.fromJson(jsonDecode(file.readAsStringSync()));
  } catch (_) {
    return null;
  }
}

/// Writes [file] by renaming a finished temporary file over it.
void writeJobFileSync(File file, JobRecord record) {
  final partial = File('${file.path}.partial');
  partial.writeAsStringSync(jsonEncode(record.toJson()), flush: true);
  partial.renameSync(file.path);
}

/// Drops the reconstruction and keeps the scaled photos and their masks.
/// The next run starts at feature extraction.
Future<void> rewindAfterMasks(String outputPath) async {
  final record = readJobFile(File(path.join(outputPath, jobFileName)));
  if (record == null || !record.turntable) return;
  final temp = Directory(path.join(outputPath, 'temp'));
  if (await temp.exists()) {
    await for (final entity in temp.list()) {
      final name = path.basename(entity.path);
      if (name == 'images_scaled' || name == 'image_masks') continue;
      await entity.delete(recursive: true);
    }
  }
  final scaled = Directory(path.join(outputPath, 'temp', 'images_scaled'));
  if (await scaled.exists()) {
    await for (final entity in scaled.list()) {
      if (entity is Directory ||
          (entity is File && !isPhotoName(entity.path))) {
        await entity.delete(recursive: true);
      }
    }
  }
  final root = Directory(outputPath);
  await for (final entity in root.list()) {
    if (entity is! File) continue;
    final name = path.basename(entity.path);
    if (name == 'textured.obj' ||
        name == 'textured.mtl' ||
        name.startsWith('textured_')) {
      await entity.delete();
    }
  }
  writeJobFileSync(
    File(path.join(outputPath, jobFileName)),
    record.copyWith(completed: jobPrepare, clearFailed: true),
  );
}

/// Removes the pipeline's working files so the next start begins again.
Future<void> clearJobTemporaryFiles(String outputPath) async {
  final temp = Directory(path.join(outputPath, 'temp'));
  if (await temp.exists()) await temp.delete(recursive: true);
  for (final name in [jobFileName, '$jobFileName.partial']) {
    final file = File(path.join(outputPath, name));
    if (await file.exists()) await file.delete();
  }
}
