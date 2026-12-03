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
