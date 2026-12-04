import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/camera_stage_view.dart';
import 'package:simple_photogrammetry_gui/projects/colmap_camera_view.dart';
import 'package:simple_photogrammetry_gui/projects/project_sources_view.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/projects/project_subtabs.dart';
import 'package:simple_photogrammetry_gui/projects/scene_view.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';

/// The body of one pipeline tab.
class ProjectStageView extends StatelessWidget {
  const ProjectStageView({
    super.key,
    required this.stage,
    required this.outputPath,
    required this.record,
    this.imageFolder = '',
    this.toolDirectory,
    this.onBuildColmapDatabase,
    this.buildingColmapDatabase = false,
  });

  final ProjectStage stage;
  final String outputPath;
  final JobRecord? record;
  final String imageFolder;
  final String? toolDirectory;
  final VoidCallback? onBuildColmapDatabase;
  final bool buildingColmapDatabase;

  @override
  Widget build(BuildContext context) {
    if (stage == ProjectStage.sources || stage == ProjectStage.masks) {
      return ProjectSourcesView(
        outputPath: outputPath,
        record: record,
        imageFolder: imageFolder,
        showMasks: stage == ProjectStage.masks,
      );
    }
    if (stage == ProjectStage.dense && outputPath.isNotEmpty) {
      final cloud = denseCloudFile(outputPath).statSync();
      final archive = File(path.join(outputPath, 'temp', 'model_dense.mvs'))
          .statSync();
      if (cloud.type == FileSystemEntityType.file ||
          (archive.type == FileSystemEntityType.file &&
              record?.failed != jobDense)) {
        return SceneView.dense(
          key: ValueKey((
            outputPath,
            cloud.modified,
            cloud.size,
            archive.modified,
          )),
          outputPath: outputPath,
        );
      }
    }
    if (stage == ProjectStage.cameras) {
      final saved = record;
      final images = saved == null
          ? null
          : cameraModelImagesFile(outputPath, saved);
      final stat = images?.statSync();
      return ProjectSubtabs(
        key: ValueKey(outputPath),
        labels: const ['Poses', 'COLMAP'],
        children: [
          if (images != null && saved != null)
            CameraStageView(
              key: ValueKey((images.path, stat?.modified, stat?.size)),
              imagesFile: images.path,
              outputFolder: outputPath,
              sourceFolder: saved.images,
              turntable: saved.usesTurntablePoses,
              toolDirectory: toolDirectory,
            )
          else
            _stageDescription(),
          ColmapCameraView(
            outputPath: outputPath,
            record: saved,
            imagesFile: images,
            onBuildDatabase: images == null ? null : onBuildColmapDatabase,
            buildingDatabase: buildingColmapDatabase,
          ),
        ],
      );
    }
    if (stage == ProjectStage.tsdf) {
      final preview = tsdfMeshRelative(outputPath);
      if (preview != null) {
        final stat = File(path.join(outputPath, preview)).statSync();
        return SceneView.tsdf(
          key: ValueKey((outputPath, stat.modified, stat.size)),
          outputPath: outputPath,
        );
      }
    }
    final preview = switch (stage) {
      ProjectStage.mesh => sceneMeshRelative(outputPath),
      ProjectStage.texture when texturedMeshReady(outputPath) =>
        texturedObjName,
      _ => null,
    };
    if (preview != null) {
      return SceneView(
        key: ValueKey((outputPath, preview)),
        outputPath: outputPath,
        textured: stage == ProjectStage.texture,
      );
    }
    return _stageDescription();
  }

  Widget _stageDescription() {
    final described = describeStage(
      stage: stage,
      outputPath: outputPath,
      record: record,
      imageFolder: imageFolder,
    );
    final cream = HexColor('#ebdbb2');
    final muted = HexColor('#bdae93');
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        Text(described.message, style: TextStyle(color: cream, fontSize: 16)),
        const SizedBox(height: 12),
        for (final entry in described.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(entry, style: TextStyle(color: muted)),
          ),
      ],
    );
  }
}
