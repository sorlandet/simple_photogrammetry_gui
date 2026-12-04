import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';

/// One pane of a project's detail, in pipeline order. These are the files a
/// person looks at, not the individual commands that produce them.
enum ProjectStage {
  settings,
  sources,
  masks,
  cameras,
  dense,
  tsdf,
  mesh,
  texture,
  splat,
  status,
}

const photogrammetryStages = [
  ProjectStage.settings,
  ProjectStage.sources,
  ProjectStage.cameras,
  ProjectStage.dense,
  ProjectStage.mesh,
  ProjectStage.texture,
  ProjectStage.status,
];

const splatStages = [
  ProjectStage.settings,
  ProjectStage.sources,
  ProjectStage.cameras,
  ProjectStage.splat,
  ProjectStage.status,
];

List<ProjectStage> stagesFor({required bool splat, bool turntable = false}) {
  final stages = List<ProjectStage>.of(
    splat ? splatStages : photogrammetryStages,
  );
  if (turntable && !splat) {
    final dense = stages.indexOf(ProjectStage.dense);
    stages.insert(dense + 1, ProjectStage.tsdf);
  }
  return stages;
}

String stageLabel(ProjectStage stage) {
  switch (stage) {
    case ProjectStage.settings:
      return 'Settings';
    case ProjectStage.sources:
      return 'Sources';
    case ProjectStage.masks:
      return 'Mask';
    case ProjectStage.cameras:
      return 'Cameras';
    case ProjectStage.dense:
      return 'Dense';
    case ProjectStage.mesh:
      return 'Mesh';
    case ProjectStage.tsdf:
      return 'TSDF';
    case ProjectStage.texture:
      return 'Texture';
    case ProjectStage.splat:
      return 'Splat';
    case ProjectStage.status:
      return 'Status';
  }
}

/// The pane that shows the result of a pipeline step.
ProjectStage stageForStep(String step) {
  switch (step) {
    case jobPrepare:
      return ProjectStage.sources;
    case jobDense:
      return ProjectStage.dense;
    case jobMesh:
    case jobTrim:
    case jobDecimate:
      return ProjectStage.mesh;
    case jobTexture:
      return ProjectStage.texture;
    case jobTrain:
      return ProjectStage.splat;
    default:
      return ProjectStage.cameras;
  }
}

int stageIndexForStep({
  required bool splat,
  required String step,
  bool turntable = false,
}) {
  final stages = stagesFor(splat: splat, turntable: turntable);
  final index = stages.indexOf(stageForStep(step));
  return index < 0 ? 0 : index;
}

/// Follows the job until the user picks a tab. Shows the mesh while
/// texturing is pending and the textured result once it is finished.
int followedStageIndex({
  required bool splat,
  bool turntable = false,
  JobRecord? record,
  String? nextStep,
}) {
  final step = nextStep == jobTexture ? jobMesh : nextStep ?? record?.completed;
  if (step == null) return 0;
  return stageIndexForStep(splat: splat, turntable: turntable, step: step);
}

/// Where a turntable job writes one COLMAP mask per scaled photo.
String maskDirectory(String outputPath) =>
    path.join(outputPath, 'temp', 'image_masks');

/// Filename order, with the number in `frame_2` before `frame_10`.
int comparePhotoNames(String a, String b) {
  final parts = RegExp(r'\d+|\D+');
  final left = parts.allMatches(a).map((match) => match.group(0)!).toList();
  final right = parts.allMatches(b).map((match) => match.group(0)!).toList();
  final count = left.length < right.length ? left.length : right.length;
  for (var i = 0; i < count; i++) {
    final an = int.tryParse(left[i]);
    final bn = int.tryParse(right[i]);
    final compared = an != null && bn != null
        ? an.compareTo(bn)
        : left[i].compareTo(right[i]);
    if (compared != 0) return compared;
  }
  return left.length.compareTo(right.length);
}

class StageDescription {
  const StageDescription({required this.message, this.entries = const []});

  final String message;
  final List<String> entries;
}

/// What a stage pane says. A missing file says the stage has not run, or
/// names the failure when this is the step that failed.
StageDescription describeStage({
  required ProjectStage stage,
  required String outputPath,
  JobRecord? record,
  String imageFolder = '',
}) {
  if (stage == ProjectStage.settings) {
    return const StageDescription(
      message: 'Mode, quality, and the project folders.',
    );
  }

  if (stage == ProjectStage.status) {
    return const StageDescription(message: 'The job log is on this tab.');
  }

  if (stage == ProjectStage.sources) {
    final folder = record?.images ?? imageFolder;
    if (folder.isEmpty) {
      return const StageDescription(message: 'No photos selected.');
    }
    // photoNamesIn returns a const empty list when the folder is missing.
    final names = [...photoNamesIn(folder)]..sort(comparePhotoNames);
    if (names.isEmpty) {
      return StageDescription(
        message: 'No photos in ${path.basename(folder)}.',
      );
    }
    final count = names.length;
    final noun = count == 1 ? 'photo' : 'photos';
    return StageDescription(
      message: '$count $noun in ${path.basename(folder)}.',
      entries: names,
    );
  }

  if (stage == ProjectStage.masks) {
    final names = [...photoNamesIn(maskDirectory(outputPath))]
      ..sort(comparePhotoNames);
    if (names.isEmpty) {
      return const StageDescription(message: 'No masks yet.');
    }
    final count = names.length;
    final noun = count == 1 ? 'mask' : 'masks';
    return StageDescription(message: '$count $noun.', entries: names);
  }

  if (stage == ProjectStage.tsdf) {
    final mesh = tsdfMeshRelative(outputPath);
    return StageDescription(
      message: mesh == null
          ? 'No TSDF mesh has been saved for this project.'
          : 'Ready · ${path.basename(mesh)}',
    );
  }

  if (record == null) {
    return const StageDescription(
      message: 'This project has not been started.',
    );
  }

  final ready = _readyFile(stage, outputPath, record);
  if (ready != null) {
    return StageDescription(message: 'Ready · ${path.basename(ready)}');
  }
  if (record.failed != null && stageForStep(record.failed!) == stage) {
    return StageDescription(
      message: 'It failed during ${stepTitle(record.failed!)}.',
    );
  }
  return const StageDescription(message: 'This stage has not run.');
}

String? _readyFile(ProjectStage stage, String outputPath, JobRecord record) {
  if (stage == ProjectStage.cameras) {
    return cameraModelImagesFile(outputPath, record)?.path;
  }
  final relative = switch (stage) {
    ProjectStage.mesh => 'temp/model_surface.ply',
    ProjectStage.texture => 'textured.obj',
    ProjectStage.splat => 'export_${record.splatSteps}.ply',
    ProjectStage.cameras ||
    ProjectStage.dense ||
    ProjectStage.tsdf ||
    ProjectStage.settings ||
    ProjectStage.sources ||
    ProjectStage.masks ||
    ProjectStage.status => null,
  };
  if (relative == null) return null;
  final file = File(path.join(outputPath, relative));
  return file.existsSync() ? file.path : null;
}

/// The second line of a project row.
String projectSubtitle(
  String outputPath, {
  JobRecord? record,
  String? liveStatus,
}) {
  if (!Directory(outputPath).existsSync()) return 'Folder missing';
  if (liveStatus != null && liveStatus.isNotEmpty) return liveStatus;
  final saved = record ?? readJobFile(File(path.join(outputPath, jobFileName)));
  if (saved == null) return 'Not started';
  final mode = saved.splat ? 'Gaussian splatting' : 'Photogrammetry';
  final next = nextJobStep(outputPath, saved);
  if (next == null) return '$mode · Done';
  if (saved.failed != null) {
    return '$mode · Failed during ${stepTitle(saved.failed!)}';
  }
  if (next == jobTexture) return '$mode · $meshReadyStatus';
  return '$mode · Stopped during ${stepTitle(next)}';
}
