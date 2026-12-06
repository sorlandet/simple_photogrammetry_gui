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
import 'package:simple_photogrammetry_gui/projects/wheel_analysis_view.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';
import 'package:simple_photogrammetry_gui/utils/tsdf_comparison.dart';
import 'package:simple_photogrammetry_gui/utils/wheel_analysis.dart';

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
    this.onRefineTurntablePoses,
    this.onStartRefinedProject,
    this.onBuildAdvancingFront,
    this.onBuildTsdfComparison,
    this.buildingTsdfComparison = false,
    this.onAnalyzeWheel,
    this.runningWheelAnalysis,
    this.refiningTurntablePoses = false,
    this.startingRefinedProject = false,
    this.buildingAdvancingFront = false,
    this.maskRefinement,
  });

  final ProjectStage stage;
  final String outputPath;
  final JobRecord? record;
  final String imageFolder;
  final String? toolDirectory;
  final VoidCallback? onBuildColmapDatabase;
  final bool buildingColmapDatabase;
  final VoidCallback? onRefineTurntablePoses;
  final VoidCallback? onStartRefinedProject;
  final VoidCallback? onBuildAdvancingFront;
  final VoidCallback? onBuildTsdfComparison;
  final bool buildingTsdfComparison;
  final ValueChanged<WheelAnalysis>? onAnalyzeWheel;
  final WheelAnalysis? runningWheelAnalysis;
  final bool refiningTurntablePoses;
  final bool startingRefinedProject;
  final bool buildingAdvancingFront;
  final Widget? maskRefinement;

  @override
  Widget build(BuildContext context) {
    if (stage == ProjectStage.sources || stage == ProjectStage.masks) {
      return ProjectSourcesView(
        outputPath: outputPath,
        record: record,
        imageFolder: imageFolder,
        showMasks: stage == ProjectStage.masks,
        maskRefinement: maskRefinement,
      );
    }
    if (stage == ProjectStage.dense && outputPath.isNotEmpty) {
      final cloud = denseCloudFile(outputPath).statSync();
      final archive = File(path.join(outputPath, 'temp', 'model_dense.mvs'))
          .statSync();
      if (cloud.type == FileSystemEntityType.file ||
          (archive.type == FileSystemEntityType.file &&
              record?.failed != jobDense)) {
        final dense = SceneView.dense(
          key: ValueKey((
            outputPath,
            cloud.modified,
            cloud.size,
            archive.modified,
          )),
          outputPath: outputPath,
        );
        if (record?.usesTurntablePoses == true && cloud.size > 0) {
          return ProjectSubtabs(
            key: ValueKey(outputPath),
            labels: const ['Cloud', 'Wheel analysis'],
            children: [
              dense,
              WheelAnalysisView(
                project: outputPath,
                onAnalyze: onAnalyzeWheel,
                running: runningWheelAnalysis,
              ),
            ],
          );
        }
        return dense;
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
            onRefinePoses: onRefineTurntablePoses,
            onStartRefinedProject: onStartRefinedProject,
            refiningPoses: refiningTurntablePoses,
            startingRefinedProject: startingRefinedProject,
          ),
        ],
      );
    }
    if (stage == ProjectStage.tsdf) {
      return _tsdfStage();
    }
    final preview = switch (stage) {
      ProjectStage.mesh => sceneMeshRelative(outputPath),
      ProjectStage.texture when texturedMeshReady(outputPath) =>
        texturedObjName,
      _ => null,
    };
    final primary = preview == null
        ? _stageDescription()
        : SceneView(
            key: ValueKey((outputPath, preview)),
            outputPath: outputPath,
            textured: stage == ProjectStage.texture,
          );
    if (stage == ProjectStage.mesh &&
        record?.usesTurntablePoses == true &&
        advancingFrontInputsReady(outputPath)) {
      final alternative = advancingFrontMeshRelative(outputPath);
      final stat = alternative == null
          ? null
          : File(path.join(outputPath, alternative)).statSync();
      return ProjectSubtabs(
        key: ValueKey(outputPath),
        labels: const ['Pipeline mesh', 'Advancing front'],
        children: [
          primary,
          if (stat != null)
            SceneView.advancingFront(
              key: ValueKey((outputPath, stat.modified, stat.size)),
              outputPath: outputPath,
            )
          else
            ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: onBuildAdvancingFront,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xffebdbb2),
                    ),
                    icon: const Icon(Icons.polyline_outlined),
                    label: Text(
                      buildingAdvancingFront
                          ? 'Building advancing front…'
                          : 'Build advancing front',
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Reuses the Dense cloud and its camera visibility.',
                    style: TextStyle(color: Color(0xffbdae93)),
                  ),
                ),
              ],
            ),
        ],
      );
    }
    return primary;
  }

  Widget _tsdfStage() {
    final comparison = tsdfComparison(outputPath);
    final saved = tsdfMeshRelative(outputPath);
    Widget preview(String file) {
      final mesh = File(file);
      final stat = mesh.statSync();
      return SceneView.tsdfComparison(
        key: ValueKey((file, stat.modified, stat.size)),
        outputPath: outputPath,
        mesh: mesh,
      );
    }

    final body = comparison == null
        ? saved == null
              ? _stageDescription()
              : preview(path.join(outputPath, saved))
        : ProjectSubtabs(
            key: ValueKey(outputPath),
            labels: [
              'Baseline',
              'Spoke protection',
              if (saved != null) 'Saved TSDF',
            ],
            children: [
              preview(comparison.baseline.path),
              preview(comparison.protected.path),
              if (saved != null) preview(path.join(outputPath, saved)),
            ],
          );
    if (onBuildTsdfComparison == null && !buildingTsdfComparison) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: buildingTsdfComparison
                    ? null
                    : onBuildTsdfComparison,
                icon: const Icon(Icons.compare_outlined),
                label: Text(
                  buildingTsdfComparison
                      ? 'Building TSDF comparison…'
                      : comparison == null
                      ? 'Build TSDF comparison'
                      : 'Rebuild TSDF comparison',
                ),
              ),
              const Text(
                'Uses new preview depth maps. Mesh and Texture are unchanged.',
                style: TextStyle(color: Color(0xffbdae93)),
              ),
            ],
          ),
        ),
        Expanded(child: body),
      ],
    );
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
