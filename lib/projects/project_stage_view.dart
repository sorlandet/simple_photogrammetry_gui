import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/camera_stage_view.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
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
  });

  final ProjectStage stage;
  final String outputPath;
  final JobRecord? record;
  final String imageFolder;
  final String? toolDirectory;

  @override
  Widget build(BuildContext context) {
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
    if (stage == ProjectStage.cameras && record != null) {
      final images = cameraModelImagesFile(outputPath, record!);
      if (images != null) {
        final stat = images.statSync();
        return CameraStageView(
          key: ValueKey((images.path, stat.modified, stat.size)),
          imagesFile: images.path,
          outputFolder: outputPath,
          sourceFolder: record!.images,
          turntable: record!.usesTurntablePoses,
          toolDirectory: toolDirectory,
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
    final described = describeStage(
      stage: stage,
      outputPath: outputPath,
      record: record,
      imageFolder: imageFolder,
    );
    final cream = HexColor('#ebdbb2');
    final muted = HexColor('#bdae93');
    final photos =
        (stage == ProjectStage.sources || stage == ProjectStage.masks) &&
        described.entries.isNotEmpty;
    final folder = stage == ProjectStage.masks
        ? maskDirectory(outputPath)
        : (record?.images ?? imageFolder);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        Text(described.message, style: TextStyle(color: cream, fontSize: 16)),
        const SizedBox(height: 12),
        if (photos)
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final name in described.entries)
                _SourcePhoto(file: File(path.join(folder, name)), name: name),
            ],
          )
        else
          for (final entry in described.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(entry, style: TextStyle(color: muted)),
            ),
      ],
    );
  }
}

class _SourcePhoto extends StatelessWidget {
  const _SourcePhoto({required this.file, required this.name});

  final File file;
  final String name;

  @override
  Widget build(BuildContext context) {
    final muted = HexColor('#bdae93');
    return GestureDetector(
      onTap: () => _open(context),
      child: SizedBox(
        width: 128,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _photo(file, width: 128, height: 96, cacheWidth: 256),
            const SizedBox(height: 4),
            Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context) {
    final cream = HexColor('#ebdbb2');
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: HexColor('#282828'),
        child: SizedBox(
          width: 860,
          height: 640,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(name, style: TextStyle(color: cream)),
                const SizedBox(height: 12),
                Expanded(child: _photo(file, fit: BoxFit.contain)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _photo(
  File file, {
  double? width,
  double? height,
  int? cacheWidth,
  BoxFit fit = BoxFit.cover,
}) {
  return Image.file(
    file,
    width: width,
    height: height,
    fit: fit,
    cacheWidth: cacheWidth,
    errorBuilder: (context, error, stack) =>
        Container(width: width, height: height, color: HexColor('#1d2021')),
  );
}
