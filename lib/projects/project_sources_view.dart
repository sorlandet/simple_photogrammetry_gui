import 'dart:io';

import 'package:flutter/material.dart';
import 'package:simple_photogrammetry_gui/projects/project_photo_gallery.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/projects/project_subtabs.dart';
import 'package:simple_photogrammetry_gui/projects/project_video.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';
import 'package:url_launcher/url_launcher.dart';

const _cream = Color(0xffebdbb2);
const _muted = Color(0xffbdae93);

class ProjectSourcesView extends StatelessWidget {
  const ProjectSourcesView({
    super.key,
    required this.outputPath,
    required this.record,
    required this.imageFolder,
    this.showMasks = false,
  });

  final String outputPath;
  final JobRecord? record;
  final String imageFolder;
  final bool showMasks;

  @override
  Widget build(BuildContext context) {
    final video = readProjectVideo(outputPath);
    final sampling = switch ((video?.stepDegrees, video?.extractionFps)) {
      (final int step, _) =>
        'Turntable · one full revolution · 360° ÷ $step° = ${360 ~/ step} photos'
            '${step == 10 ? ' (debug)' : ''}',
      (null, final double fps) =>
        'Video sampling · ${fps.toStringAsFixed(2)} fps',
      _ => null,
    };
    return ProjectSubtabs(
      key: ValueKey(outputPath),
      initialIndex: showMasks
          ? 2
          : video == null
          ? 1
          : 0,
      labels: const ['Video', 'Images', 'Masks'],
      children: [
        _VideoDetails(video: video),
        _sourceGallery(ProjectStage.sources, sampling: sampling),
        _sourceGallery(ProjectStage.masks),
      ],
    );
  }

  Widget _sourceGallery(ProjectStage stage, {String? sampling}) {
    final data = describeStage(
      stage: stage,
      outputPath: outputPath,
      record: record,
      imageFolder: imageFolder,
    );
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(data.message, style: const TextStyle(color: _cream, fontSize: 16)),
        if (sampling != null) ...[
          const SizedBox(height: 4),
          Text(sampling, style: const TextStyle(color: _muted, fontSize: 13)),
        ],
        if (data.entries.isNotEmpty) ...[
          const SizedBox(height: 12),
          projectPhotoGallery(
            stage == ProjectStage.masks
                ? maskDirectory(outputPath)
                : (record?.images ?? imageFolder),
            data.entries,
          ),
        ],
      ],
    );
  }
}

class _VideoDetails extends StatelessWidget {
  const _VideoDetails({required this.video});

  final ProjectVideo? video;

  @override
  Widget build(BuildContext context) {
    final saved = video;
    if (saved == null) {
      return const Center(
        child: Text(
          'This project has no source video.',
          style: TextStyle(color: _muted),
        ),
      );
    }
    final analysis = saved.analysis;
    final period = analysis?.periodSeconds;
    final frames = saved.frames;
    final step = saved.stepDegrees;
    final tilt = saved.tiltDegrees;
    final roll = saved.rollDegrees;
    final duration = saved.durationSeconds;
    final fps = saved.extractionFps;
    final source = saved.videoPath;
    final available = source != null && File(source).existsSync();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 8,
          children: [
            Text(
              saved.name,
              style: const TextStyle(color: _cream, fontSize: 18),
            ),
            if (available)
              OutlinedButton.icon(
                onPressed: () => _openVideo(context, source),
                style: OutlinedButton.styleFrom(foregroundColor: _cream),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Open video'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SelectableText(
          source == null
              ? 'The original video path was not saved.'
              : available
              ? source
              : 'Video file missing · $source',
          style: const TextStyle(color: _muted),
        ),
        if (saved.reanalyzed) ...[
          const SizedBox(height: 8),
          const Text(
            'Rotation reanalyzed from the source video. Camera angles are from the saved capture.',
            style: TextStyle(color: _muted),
          ),
        ],
        const SizedBox(height: 18),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            if (period != null)
              _metric('Rotation period', '${period.toStringAsFixed(2)} s'),
            if (analysis != null)
              _metric(
                'Total rotation',
                '${analysis.turnDegrees.toStringAsFixed(1)}°',
              ),
            if (tilt != null)
              _metric('Camera tilt from axis', '${tilt.toStringAsFixed(1)}°'),
            if (roll != null)
              _metric('Camera roll', '${roll.toStringAsFixed(2)}°'),
            if (frames != null)
              _metric(
                'Exported frames',
                '$frames ${frames == 1 ? 'photo' : 'photos'}${step == null ? '' : ' · every $step°'}',
              ),
            if (duration != null)
              _metric('Video duration', '${duration.toStringAsFixed(2)} s'),
            if (fps != null)
              _metric('Extraction rate', '${fps.toStringAsFixed(2)} fps'),
          ],
        ),
        if (analysis != null && analysis.selections.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Available sampling · ${analysis.selections.entries.map((row) => '${row.key}° / ${row.value.length} photos').join(' · ')}',
            style: const TextStyle(color: _muted),
          ),
        ],
      ],
    );
  }

  Future<void> _openVideo(BuildContext context, String source) async {
    try {
      if (await launchUrl(
        Uri.file(source),
        mode: LaunchMode.externalApplication,
      ))
        return;
    } catch (_) {
      // The file may have been moved since the tab opened.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open the source video.')),
    );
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
}
