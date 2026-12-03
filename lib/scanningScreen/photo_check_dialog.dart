import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/photo_check.dart';

enum PhotoCheckChoice { continueAnyway, leaveOut }

/// A stand-in for the photo thumbnail. Tests pass one so they never decode a
/// file inside the widget binding.
typedef PhotoThumbnail = Widget Function(String imageFolder, String name);

/// Warns about the photo set. Continue anyway is always one of the actions.
/// Leave out is offered only when flagged photos can be moved inside the project.
Future<PhotoCheckChoice?> showPhotoCheckDialog(
  BuildContext context, {
  required PhotoCheck report,
  required String imageFolder,
  required bool canLeaveOut,
  PhotoThumbnail? thumbnail,
}) {
  final text = HexColor('#ebdbb2');
  final muted = HexColor('#bdae93');
  final thumb = thumbnail ?? _fileThumbnail;
  final offerLeaveOut = canLeaveOut && report.leaveOut.isNotEmpty;
  return showDialog<PhotoCheckChoice>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text(
        'These photos may reconstruct poorly',
        style: TextStyle(color: text),
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (report.tooFew)
                _line(fewPhotosSentence(report.photoCount), text),
              if (report.blurry.isNotEmpty) ...[
                _heading('Blurry', text),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final photo in report.blurry)
                      SizedBox(
                        width: 96,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            thumb(imageFolder, photo.name),
                            const SizedBox(height: 4),
                            Text(
                              photo.name,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: muted, fontSize: 11),
                            ),
                            Text(
                              '${photo.sharpnessLabel}',
                              style: TextStyle(color: muted, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
              if (report.duplicates.isNotEmpty) ...[
                _heading('Near-duplicates', text),
                for (final group in report.duplicates)
                  _line(duplicateSentence(group), muted),
              ],
              if (report.differentSize.isNotEmpty) ...[
                _heading('Different size', text),
                if (!report.sizesShareMajority)
                  _line('The photos are more than one size.', muted),
                for (final photo in report.differentSize)
                  _line(
                    sizeSentence(
                      photo,
                      commonWidth: report.sizesShareMajority
                          ? report.commonWidth
                          : null,
                      commonHeight: report.sizesShareMajority
                          ? report.commonHeight
                          : null,
                    ),
                    muted,
                  ),
              ],
              if (report.differentShape.isNotEmpty) ...[
                _heading('Different shape', text),
                if (!report.shapesShareMajority)
                  _line('The photos have more than one shape.', muted),
                for (final photo in report.differentShape)
                  _line(shapeSentence(photo), muted),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (offerLeaveOut)
          TextButton(
            onPressed: () => Navigator.pop(context, PhotoCheckChoice.leaveOut),
            child: Text(
              'Leave out flagged photos',
              style: TextStyle(color: muted),
            ),
          ),
        TextButton(
          onPressed: () =>
              Navigator.pop(context, PhotoCheckChoice.continueAnyway),
          child: Text('Continue anyway', style: TextStyle(color: text)),
        ),
      ],
    ),
  );
}

Widget _heading(String label, Color color) {
  return Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 8),
    child: Text(label, style: TextStyle(color: color, fontSize: 16)),
  );
}

Widget _line(String label, Color color) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(label, style: TextStyle(color: color)),
  );
}

Widget _fileThumbnail(String imageFolder, String name) {
  return Image.file(
    File(path.join(imageFolder, name)),
    width: 96,
    height: 72,
    fit: BoxFit.cover,
    cacheWidth: 192,
    errorBuilder: (context, error, stack) =>
        Container(width: 96, height: 72, color: HexColor('#1d2021')),
  );
}
