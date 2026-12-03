import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

enum JobChoice { resume, startOver }

/// Asks whether to continue a job that quit, crashed, or failed.
Future<JobChoice?> showJobResumeDialog(
  BuildContext context,
  JobRecord record,
  String nextStep,
) {
  final text = HexColor('#ebdbb2');
  final muted = HexColor('#bdae93');
  return showDialog<JobChoice>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text(
        record.failed == null ? 'Resume this job?' : 'Retry this job?',
        style: TextStyle(color: text),
      ),
      content: Text(
        resumePrompt(record, nextStep),
        style: TextStyle(color: text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, JobChoice.startOver),
          child: Text('Start over', style: TextStyle(color: muted)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, JobChoice.resume),
          child: Text(resumeActionLabel(record), style: TextStyle(color: text)),
        ),
      ],
    ),
  );
}

/// Asks whether the mesh on screen is the one to texture.
Future<bool> showMeshTextureDialog(BuildContext context) {
  final text = HexColor('#ebdbb2');
  final muted = HexColor('#bdae93');
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text('Texture this mesh?', style: TextStyle(color: text)),
      content: Text(
        'The mesh is ready. Look at the Scene tab. Texturing starts when you confirm it.',
        style: TextStyle(color: text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Not yet', style: TextStyle(color: muted)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text('Texture', style: TextStyle(color: text)),
        ),
      ],
    ),
  ).then((answer) => answer ?? false);
}
