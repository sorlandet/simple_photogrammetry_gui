import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';
import 'package:simple_photogrammetry_gui/utils/video_frames.dart';

/// How many frames to take from the video. [perSecond] chooses
/// [framesPerSecond]. Otherwise [targetCount] is spread across the video.
class VideoFrameRequest {
  const VideoFrameRequest({
    required this.name,
    required this.perSecond,
    required this.framesPerSecond,
    required this.targetCount,
    required this.turntable,
  });

  /// The project name the user accepted. The view turns it into a folder name.
  final String name;
  final bool perSecond;
  final double framesPerSecond;
  final int targetCount;

  /// The object spins and the camera stays still. The job cuts out the background.
  final bool turntable;
}

Future<int?> showTurntableDegreeDialog(
  BuildContext context, {
  required TurnAnalysis analysis,
}) {
  final text = HexColor('#ebdbb2');
  final muted = HexColor('#bdae93');
  final period = analysis.periodSeconds!.toStringAsFixed(2);
  final tilt = analysis.tiltDegrees.toStringAsFixed(1);
  return showDialog<int>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text('Keep a photo', style: TextStyle(color: text)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('One revolution in $period s', style: TextStyle(color: text)),
          Text(
            'Camera tilt $tilt° from the rotation axis',
            style: TextStyle(color: text),
          ),
          const SizedBox(height: 12),
          for (final entry in turntableFrameCounts.entries)
            TextButton(
              onPressed: analysis.selections.containsKey(entry.key)
                  ? () => Navigator.pop(context, entry.key)
                  : null,
              child: Text(
                'Every ${entry.key}° · ${entry.value} photos${entry.key == 10 ? ' (debug)' : ''}',
                style: TextStyle(
                  color: analysis.selections.containsKey(entry.key)
                      ? text
                      : muted,
                ),
              ),
            ),
          if (analysis.selections.length < turntableFrameCounts.length)
            Text(
              'Some steps need more source frames.',
              style: TextStyle(color: muted),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: muted)),
        ),
      ],
    ),
  );
}

/// Asks how to sample the video. Returns null when dismissed.
Future<VideoFrameRequest?> showVideoDialog(BuildContext context) {
  return showDialog<VideoFrameRequest>(
    context: context,
    builder: (context) => const _VideoDialog(),
  );
}

class _VideoDialog extends StatefulWidget {
  const _VideoDialog();

  @override
  State<_VideoDialog> createState() => _VideoDialogState();
}

class _VideoDialogState extends State<_VideoDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _fps = TextEditingController(text: '2');
  final TextEditingController _count = TextEditingController(text: '40');
  bool _perSecond = true;
  bool _turntable = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _fps.dispose();
    _count.dispose();
    super.dispose();
  }

  void _choose() {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Enter a project name.');
      return;
    }
    if (_turntable) {
      Navigator.pop(
        context,
        VideoFrameRequest(
          name: _name.text,
          perSecond: true,
          framesPerSecond: double.tryParse(_fps.text.trim()) ?? 2,
          targetCount: int.tryParse(_count.text.trim()) ?? 40,
          turntable: true,
        ),
      );
      return;
    }
    if (_perSecond) {
      final fps = double.tryParse(_fps.text.trim());
      if (fps == null || fps <= 0) {
        setState(() => _error = 'Enter a number greater than zero.');
        return;
      }
      Navigator.pop(
        context,
        VideoFrameRequest(
          name: _name.text,
          perSecond: true,
          framesPerSecond: fps,
          targetCount: int.tryParse(_count.text.trim()) ?? 40,
          turntable: _turntable,
        ),
      );
      return;
    }
    final count = int.tryParse(_count.text.trim());
    if (count == null || count <= 0) {
      setState(() => _error = 'Enter a number greater than zero.');
      return;
    }
    Navigator.pop(
      context,
      VideoFrameRequest(
        name: _name.text,
        perSecond: false,
        framesPerSecond: double.tryParse(_fps.text.trim()) ?? 2,
        targetCount: count,
        turntable: _turntable,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = HexColor('#ebdbb2');
    final muted = HexColor('#bdae93');
    final teal = HexColor('#458588');
    TextStyle choice(bool selected) =>
        TextStyle(color: selected ? teal : muted);
    return AlertDialog(
      backgroundColor: HexColor('#282828'),
      title: Text('Select Video', style: TextStyle(color: text)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _turntable ? turntableHint : cameraMovementHint,
            style: TextStyle(color: text),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            style: TextStyle(color: text),
            decoration: InputDecoration(
              labelText: 'Project name',
              labelStyle: TextStyle(color: muted),
              enabledBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: muted),
              ),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: teal),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => setState(() {
              _turntable = !_turntable;
              _error = null;
            }),
            child: Text('Turntable', style: choice(_turntable)),
          ),
          if (!_turntable)
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    _perSecond = true;
                    _error = null;
                  }),
                  child: Text('Frames per second', style: choice(_perSecond)),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _perSecond = false;
                    _error = null;
                  }),
                  child: Text('Target count', style: choice(!_perSecond)),
                ),
              ],
            ),
          if (!_turntable)
            TextField(
              controller: _perSecond ? _fps : _count,
              keyboardType: TextInputType.number,
              style: TextStyle(color: text),
              decoration: InputDecoration(
                labelText: _perSecond ? 'Frames per second' : 'Frames',
                labelStyle: TextStyle(color: muted),
                enabledBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: muted),
                ),
                focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: teal),
                ),
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: muted)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: muted)),
        ),
        TextButton(
          onPressed: _choose,
          child: Text('Choose video', style: TextStyle(color: text)),
        ),
      ],
    );
  }
}
