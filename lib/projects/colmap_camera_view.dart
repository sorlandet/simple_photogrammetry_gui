import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/project_photo_gallery.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/projects/scene_view.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:simple_photogrammetry_gui/utils/refined_turntable_project.dart';
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';
import 'package:url_launcher/url_launcher.dart';

const _cream = Color(0xffebdbb2);
const _muted = Color(0xffbdae93);

class ColmapCameraView extends StatelessWidget {
  const ColmapCameraView({
    super.key,
    required this.outputPath,
    required this.record,
    required this.imagesFile,
    this.onBuildDatabase,
    this.buildingDatabase = false,
    this.onRefinePoses,
    this.onStartRefinedProject,
    this.refiningPoses = false,
    this.startingRefinedProject = false,
  });

  final String outputPath;
  final JobRecord? record;
  final File? imagesFile;
  final VoidCallback? onBuildDatabase;
  final bool buildingDatabase;
  final VoidCallback? onRefinePoses;
  final VoidCallback? onStartRefinedProject;
  final bool refiningPoses;
  final bool startingRefinedProject;

  @override
  Widget build(BuildContext context) {
    final prepared = path.join(outputPath, 'temp', 'images_scaled');
    final undistorted = path.join(outputPath, 'temp', 'dense', 'images');
    final inputs = [...photoNamesIn(prepared)]..sort(comparePhotoNames);
    final outputs = [...photoNamesIn(undistorted)]..sort(comparePhotoNames);
    final features = path.join(outputPath, 'temp', 'colmap_features');
    final featureDatabase = File(path.join(features, 'database.db'));
    final report =
        record?.usesTurntablePoses == true &&
            featureDatabase.statSync().size > 0
        ? _readReport(File(path.join(features, 'report.json')))
        : null;
    final database = report == null
        ? File(path.join(outputPath, 'temp', 'database.db'))
        : featureDatabase;
    final databaseReady = database.statSync().size > 0;
    final images = report == null
        ? imagesFile
        : File(path.join(features, 'sparse', 'images.bin'));
    final sparseFiles = [
      if (images != null)
        for (final name in ['cameras', 'images', 'points3D'])
          File(
            path.join(
              images.parent.path,
              '$name${path.extension(images.path)}',
            ),
          ),
    ].where((file) => file.existsSync()).toList();
    final poseReport = _readReport(activeRefinedPoseReport(outputPath));
    final rimGeometry = poseReport?['method'] == 'rim_geometry';
    final refined = refinedTurntablePosesReady(outputPath)
        ? _readReport(
            File(path.join(refinedCameraDirectory(outputPath), 'report.json')),
          )
        : null;
    final canRefine =
        report != null &&
        images != null &&
        sparseViewerReady(images) &&
        File(path.join(outputPath, turntableCaptureFileName)).existsSync() &&
        (poseReport == null || rimGeometry);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (poseReport != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              rimGeometry ? 'Active poses · fitted rim geometry' : 'Active poses · COLMAP guided matching and shared-axis adjustment',
              style: const TextStyle(color: _cream),
            ),
          ),
        if (databaseReady) ...[
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                path.basename(database.path),
                style: const TextStyle(color: _cream, fontSize: 18),
              ),
              OutlinedButton.icon(
                onPressed: () => _openFolder(context, database.parent),
                style: OutlinedButton.styleFrom(foregroundColor: _cream),
                icon: const Icon(Icons.folder_open),
                label: const Text('Open database folder'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(database.path, style: const TextStyle(color: _muted)),
        ] else
          const Text(
            'No COLMAP feature database yet.',
            style: TextStyle(color: _muted),
          ),
        if (images != null && sparseViewerReady(images)) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => _openTracks(context, images),
              style: OutlinedButton.styleFrom(foregroundColor: _cream),
              icon: const Icon(Icons.threed_rotation),
              label: const Text('Inspect 3D tracks'),
            ),
          ),
        ],
        if (record?.usesTurntablePoses == true && report == null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: buildingDatabase ? null : onBuildDatabase,
              style: OutlinedButton.styleFrom(foregroundColor: _cream),
              icon: buildingDatabase
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow),
              label: Text(
                buildingDatabase
                    ? 'Building feature database…'
                    : 'Build feature database',
              ),
            ),
          ),
        ],
        if (canRefine) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: refined == null
                  ? onRefinePoses
                  : onStartRefinedProject,
              style: OutlinedButton.styleFrom(foregroundColor: _cream),
              icon: const Icon(Icons.tune),
              label: Text(
                refined == null
                    ? refiningPoses
                          ? 'Refining turntable poses…'
                          : 'Refine turntable poses'
                    : startingRefinedProject
                    ? 'Preparing refined project…'
                    : 'Reconstruct with refined poses',
              ),
            ),
          ),
          if (refined != null)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Guided matching · 4 px · opens a separate reconstruction project',
                style: TextStyle(color: _muted),
              ),
            ),
        ],
        if (report != null) ...[
          const SizedBox(height: 12),
          const Text(
            'SIFT · masked frames · fixed turntable poses',
            style: TextStyle(color: _muted),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (key, label) in [
                ('images', 'Images'),
                ('keypoints', 'Keypoints'),
                ('verified_pairs', 'Verified pairs'),
                ('verified_matches', 'Verified matches'),
                ('points', 'Sparse points'),
                ('observations', 'Track observations'),
                ('mean_reprojection_error', 'Mean reprojection error'),
              ])
                if (report[key] case final num value)
                  _metric(
                    label,
                    key == 'mean_reprojection_error'
                        ? '${value.toStringAsFixed(2)} px'
                        : value.toString(),
                  ),
            ],
          ),
        ],
        if (sparseFiles.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final file in sparseFiles)
                Tooltip(
                  message: path.relative(file.path, from: outputPath),
                  child: Chip(
                    label: Text(path.basename(file.path)),
                    backgroundColor: const Color(0xff342f2a),
                    labelStyle: const TextStyle(color: _cream),
                    side: const BorderSide(color: Color(0xff49453e)),
                  ),
                ),
            ],
          ),
        ],
        for (final (label, folder, names) in [
          ('Prepared images', prepared, inputs),
          ('Undistorted images', undistorted, outputs),
        ])
          if (names.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              '$label · ${names.length}',
              style: const TextStyle(color: _cream, fontSize: 16),
            ),
            const SizedBox(height: 8),
            projectPhotoGallery(folder, names),
          ],
      ],
    );
  }

  void _openTracks(BuildContext context, File images) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: const Color(0xff141a1f),
        insetPadding: const EdgeInsets.all(20),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1200,
          height: 800,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 16, right: 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Sparse reconstruction',
                        style: TextStyle(color: _cream),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close track viewer',
                      color: _cream,
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SceneView.colmap(outputPath: outputPath, images: images),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Map<String, dynamic>? _readReport(File report) {
    try {
      final data = jsonDecode(report.readAsStringSync());
      return data is Map<String, dynamic> ? data : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Widget _metric(String label, String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xff342f2a),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(color: _cream, fontSize: 17)),
      ],
    ),
  );

  Future<void> _openFolder(BuildContext context, Directory directory) async {
    try {
      if (await launchUrl(
        Uri.directory(directory.path),
        mode: LaunchMode.externalApplication,
      ))
        return;
    } catch (_) {
      // The directory may have been moved after opening the tab.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the database folder.')),
      );
    }
  }
}
