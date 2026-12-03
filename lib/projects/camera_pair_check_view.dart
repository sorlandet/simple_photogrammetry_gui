import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/colmap_cameras.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_camera_check.dart';

const _median = Color(0xff83a598);
const _p90 = Color(0xfffabd2f);
const _muted = Color(0xffbdae93);

class CameraPairCheckView extends StatefulWidget {
  const CameraPairCheckView({
    super.key,
    required this.model,
    required this.outputFolder,
    required this.toolDirectory,
    required this.angles,
    required this.selected,
    required this.onSelect,
    this.check,
  });

  final ColmapCameraModel model;
  final String outputFolder;
  final String? toolDirectory;
  final List<double>? angles;
  final int selected;
  final ValueChanged<int> onSelect;
  final TurntableCameraCheck? check;

  @override
  State<CameraPairCheckView> createState() => _CameraPairCheckViewState();
}

class _CameraPairCheckViewState extends State<CameraPairCheckView> {
  late final _check = widget.check ?? TurntableCameraCheck();
  CameraPairReport? _report;
  String? _failure;
  bool _running = false;

  @override
  void dispose() {
    _check.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_running) return;
    setState(() {
      _running = true;
      _report = null;
      _failure = null;
    });
    try {
      final report = await _check.run(
        model: widget.model,
        outputFolder: widget.outputFolder,
        toolDirectory: widget.toolDirectory,
        angles: widget.angles,
      );
      if (mounted) setState(() => _report = report);
    } on Exception catch (error) {
      if (mounted) {
        final message = error is FormatException
            ? error.message
            : 'Camera check failed.';
        setState(() => _failure = message);
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final selected = report?.pairs
        .where((pair) => pair.first == widget.selected)
        .firstOrNull;
    final worst = report?.worst;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xff212121),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Camera pose check',
                style: TextStyle(color: _muted, fontSize: 17),
              ),
              TextButton(
                onPressed: _running ? null : _start,
                child: Text(
                  _report == null ? 'Check camera poses' : 'Run again',
                ),
              ),
              if (worst != null)
                TextButton(
                  onPressed: () => _showPair(worst),
                  child: const Text('Show worst pair'),
                ),
            ],
          ),
          if (_running) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text(
              'Tracking points inside the frame masks…',
              style: TextStyle(color: _muted),
            ),
          ],
          if (_failure case final String failure)
            Text(failure, style: const TextStyle(color: _p90)),
          if (report != null) ...[
            const Row(
              children: [
                Text('Epipolar error (px)', style: TextStyle(color: _muted)),
                Spacer(),
                Text('Median', style: TextStyle(color: _median)),
                SizedBox(width: 12),
                Text('P90', style: TextStyle(color: _p90)),
              ],
            ),
            _chart(report),
            if (worst == null)
              const Text(
                'Insufficient evidence in all pairs.',
                style: TextStyle(color: _muted),
              ),
            if (selected != null)
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _pairSummary(selected),
                    style: const TextStyle(color: _muted),
                  ),
                  TextButton(
                    onPressed: () => _showPair(selected),
                    child: const Text('View pair'),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }

  Widget _chart(CameraPairReport report) {
    final pairs = report.pairs;
    final peak = report.worst?.p90;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 44,
          height: 91,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                peak == null ? '–' : peak.toStringAsFixed(1),
                style: const TextStyle(color: _muted),
              ),
              const Text('0', style: TextStyle(color: _muted)),
            ],
          ),
        ),
        Expanded(
          child: SizedBox(
            height: 88,
            child: LayoutBuilder(
              builder: (context, constraints) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: pairs.isEmpty
                    ? null
                    : (event) {
                        final index =
                            (event.localPosition.dx *
                                    pairs.length /
                                    constraints.maxWidth)
                                .floor()
                                .clamp(0, pairs.length - 1);
                        _showPair(pairs[index]);
                      },
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _PairErrors(pairs, widget.selected, peak ?? 0),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _pairSummary(CameraPair pair) {
    final measured = pair.p90 == null
        ? (pair.missingFrame
              ? 'Frame or mask unavailable'
              : 'Insufficient evidence')
        : 'Median ${pair.p50!.toStringAsFixed(1)} px · P90 ${pair.p90!.toStringAsFixed(1)} px';
    return 'Frames ${pair.first + 1} → ${pair.second + 1} · ${pair.tracks} tracks · $measured';
  }

  void _showPair(CameraPair pair) {
    widget.onSelect(pair.first);
    final a = _pairPhoto(
      pair.first,
      pair.matches.map((point) => Offset(point.$1, point.$2)).toList(),
    );
    final b = _pairPhoto(
      pair.second,
      pair.matches.map((point) => Offset(point.$3, point.$4)).toList(),
    );
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: const Color(0xff212121),
        child: SizedBox(
          width: 1000,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_pairSummary(pair), style: const TextStyle(color: _muted)),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, constraints) => constraints.maxWidth < 580
                      ? Column(children: [a, const SizedBox(height: 12), b])
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: a),
                            const SizedBox(width: 12),
                            Expanded(child: b),
                          ],
                        ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pairPhoto(int index, List<Offset> marks) {
    final pose = widget.model.poses[index];
    final camera = widget.model.intrinsics[pose.cameraId];
    final file = calibratedCameraFrame(
      path.join(widget.outputFolder, 'temp', 'images_scaled'),
      pose.name,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(pose.name, style: const TextStyle(color: _muted)),
        AspectRatio(
          aspectRatio: camera == null ? 16 / 9 : camera.width / camera.height,
          child: file == null
              ? const Center(
                  child: Text(
                    'Frame unavailable',
                    style: TextStyle(color: _muted),
                  ),
                )
              : Image.file(
                  file,
                  fit: BoxFit.contain,
                  frameBuilder: (context, image, frame, sync) => Stack(
                    fit: StackFit.expand,
                    children: [
                      image,
                      if (frame != null)
                        CustomPaint(painter: _PairMarks(marks)),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _PairErrors extends CustomPainter {
  _PairErrors(this.pairs, this.selected, this.peak);

  final List<CameraPair> pairs;
  final int selected;
  final double peak;

  @override
  void paint(Canvas canvas, Size size) {
    if (pairs.isEmpty) return;
    final width = size.width / pairs.length;
    final gain = peak == 0 ? 0 : (size.height - 6) / peak;
    final paint = Paint()..strokeWidth = math.max(1.0, width * .68);
    for (var i = 0; i < pairs.length; i++) {
      final pair = pairs[i];
      final x = (i + .5) * width;
      final bottom = Offset(x, size.height - 2);
      if (pair.first == selected) {
        canvas.drawRect(
          Rect.fromLTWH(i * width, 0, width, size.height),
          Paint()..color = Colors.white12,
        );
      }
      paint.color = pair.p90 == null ? Colors.white38 : _p90;
      final tall = pair.p90 == null ? 3.0 : pair.p90! * gain;
      canvas.drawLine(bottom, bottom - Offset(0, tall), paint);
      if (pair.p50 != null) {
        paint.color = _median;
        canvas.drawLine(bottom, bottom - Offset(0, pair.p50! * gain), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_PairErrors old) =>
      old.pairs != pairs || old.selected != selected;
}

class _PairMarks extends CustomPainter {
  _PairMarks(this.marks);

  final List<Offset> marks;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < marks.length; i++) {
      final mark = marks[i];
      final point = Offset(mark.dx * size.width, mark.dy * size.height);
      final color = HSVColor.fromAHSV(
        1,
        ((i * 137) % 360).toDouble(),
        .75,
        1,
      ).toColor();
      canvas.drawCircle(point, 5, Paint()..color = Colors.black87);
      canvas.drawCircle(point, 3.5, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_PairMarks old) => old.marks != marks;
}
