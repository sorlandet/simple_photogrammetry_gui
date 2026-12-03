import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

/// The body of one pipeline tab. A Flutter view, not a web view.
class ProjectStageView extends StatelessWidget {
  const ProjectStageView({
    super.key,
    required this.stage,
    required this.outputPath,
    required this.record,
    this.imageFolder = '',
  });

  final ProjectStage stage;
  final String outputPath;
  final JobRecord? record;
  final String imageFolder;

  @override
  Widget build(BuildContext context) {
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
