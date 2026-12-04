import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/project_actions.dart';
import 'package:simple_photogrammetry_gui/utils/copyImageFolder.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';
import 'package:simple_photogrammetry_gui/utils/wheel_geometry.dart';

const _poseModelFiles = ['cameras.txt', 'images.txt', 'points3D.txt'];

String refinedCameraDirectory(String project) =>
    path.join(project, 'temp', 'colmap_refined');

File activeRefinedPoseReport(String project) =>
    File(path.join(project, 'temp', 'sparse', '0', 'refinement.json'));

bool refinedTurntablePosesReady(String project) {
  return _poseFitReady(refinedCameraDirectory(project));
}

bool _poseFitReady(String folder) {
  return File(path.join(folder, 'report.json')).existsSync() &&
      _poseModelFiles.every(
        (name) => File(path.join(folder, 'sparse', name)).statSync().size > 0,
      );
}

/// Starts an independent reconstruction from the adjusted camera model.
/// Only complete inputs and a resumable job become visible in [destination].
Future<JobRecord> createRefinedTurntableProject(
  String source,
  String destination,
  JobRecord original, {
  WheelGeometry? geometry,
  bool useFittedRimPoses = false,
}) async {
  final refined =
      geometry?.fitDirectory(source) ?? refinedCameraDirectory(source);
  if (!original.usesTurntablePoses || !_poseFitReady(refined)) {
    throw StateError(
      'Refine the turntable poses before starting a new reconstruction.',
    );
  }
  final keepSourcePoses = geometry != null && !useFittedRimPoses;
  final sourceModel = keepSourcePoses
      ? cameraModelImagesFile(source, original)
      : null;
  if (keepSourcePoses && sourceModel == null) {
    throw StateError('The source camera model is incomplete.');
  }
  final target = Directory(destination);
  if (FileSystemEntity.typeSync(destination) != FileSystemEntityType.notFound) {
    throw FileSystemException(
      'The refined project folder already exists',
      destination,
    );
  }
  final stage = await target.parent.createTemp('.refined-');
  try {
    final stagedImages = importedImagesPath(stage.path);
    await Directory(stagedImages).create();
    await copyImageFolder(original.images, stagedImages, () => false);
    final prepared = path.join('temp', 'images_scaled');
    final stagedPrepared = path.join(stage.path, prepared);
    await Directory(stagedPrepared).create(recursive: true);
    await copyImageFolder(
      path.join(source, prepared),
      stagedPrepared,
      () => false,
    );
    if (!copiedPhotosComplete(
      photoNamesIn(stagedImages),
      photoSizesIn(stagedPrepared),
    )) {
      throw StateError('The prepared photos do not cover the original frames.');
    }
    final masks = path.join('temp', 'image_masks');
    final stagedMasks = path.join(stage.path, masks);
    final fittedMasks = geometry == null
        ? path.join(source, masks)
        : path.join(refined, 'masks');
    if (!masksCoverPhotos(stagedPrepared, fittedMasks)) {
      throw StateError('A mask is missing for one of the prepared photos.');
    }
    await Directory(stagedMasks).create(recursive: true);
    for (final name in photoNamesIn(stagedPrepared)) {
      final mask = '$name.png';
      await File(path.join(fittedMasks, mask))
          .copy(path.join(stagedMasks, mask));
    }
    final stagedSparse = path.join(stage.path, 'temp', 'sparse', '0');
    await Directory(stagedSparse).create(recursive: true);
    final modelDirectory =
        sourceModel?.parent.path ?? path.join(refined, 'sparse');
    final extension = sourceModel == null
        ? '.txt'
        : path.extension(sourceModel.path);
    for (final model in ['cameras', 'images', 'points3D', 'rigs', 'frames']) {
      final name = '$model$extension';
      final file = File(path.join(modelDirectory, name));
      if (await file.exists()) await file.copy(path.join(stagedSparse, name));
    }
    if (cameraModelImagesFile(stage.path, original) == null) {
      throw StateError('The staged camera model is incomplete.');
    }
    final poseReport = keepSourcePoses
        ? activeRefinedPoseReport(source)
        : File(path.join(refined, 'report.json'));
    if (await poseReport.exists())
      await poseReport.copy(activeRefinedPoseReport(stage.path).path);
    if (geometry != null) {
      await geometry.save(stage.path);
      await File(path.join(refined, 'report.json'))
          .copy(path.join(stage.path, 'rim_mask_report.json'));
    }
    for (final (name, directory) in [
      (
        turntableCaptureFileName,
        geometry != null && useFittedRimPoses ? refined : source,
      ),
      ('video_import.json', source),
      if (geometry == null) (wheelGeometryFileName, source),
    ]) {
      final file = File(path.join(directory, name));
      if (await file.exists()) await file.copy(path.join(stage.path, name));
    }
    final job = JobRecord(
      images: importedImagesPath(destination),
      splat: false,
      quality: original.quality,
      matching: original.matching,
      overlap: original.overlap,
      meshing: original.meshing,
      splatSteps: original.splatSteps,
      singleCamera: true,
      turntable: true,
      completed: jobAlign,
    );
    await writeProjectDescription(
      stage.path,
      '${geometry == null ? 'Refined turntable poses' : 'Rim geometry'} from ${path.basename(source)}',
    );
    await writeSourceFolder(stage.path, job.images);
    writeJobFileSync(File(path.join(stage.path, jobFileName)), job);
    await stage.rename(destination);
    return job;
  } finally {
    if (await stage.exists()) await stage.delete(recursive: true);
  }
}
