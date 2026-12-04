import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:simple_photogrammetry_gui/projects/camera_pair_check_view.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/alignment_quality.dart';
import 'package:simple_photogrammetry_gui/utils/colmap_cameras.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_camera_check.dart';

const _cream = Color(0xffebdbb2);
const _muted = Color(0xffbdae93);
const _accent = Color(0xff83a598);
const _selected = Color(0xfffabd2f);
const _surface = Color(0xff212121);

typedef _Turn = ({List<double> angles, List<double> gaps, double tilt});
typedef _CameraData = ({ColmapCameraModel model, _Turn? turn, int photos});

class CameraStageView extends StatefulWidget {
  const CameraStageView({
    super.key,
    required this.imagesFile,
    required this.outputFolder,
    required this.sourceFolder,
    required this.turntable,
    this.toolDirectory,
  });

  final String imagesFile;
  final String outputFolder;
  final String sourceFolder;
  final bool turntable;
  final String? toolDirectory;

  @override
  State<CameraStageView> createState() => _CameraStageViewState();
}

class _CameraStageViewState extends State<CameraStageView>
    with AutomaticKeepAliveClientMixin<CameraStageView> {
  final _focus = FocusNode(debugLabel: 'Cameras');
  late final Future<_CameraData> _cameraData;
  var _selectedIndex = 0;
  var _side = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    final images = widget.imagesFile;
    final source = widget.sourceFolder;
    final capture = widget.turntable
        ? path.join(widget.outputFolder, turntableCaptureFileName)
        : null;
    _cameraData = Isolate.run(() {
      final model = readColmapCameraModel(images);
      return (
        model: model,
        turn: capture == null ? null : _readTurn(capture, model.poses),
        photos: countPhotos(source),
      );
    });
  }

  void _select(int index) => setState(() => _selectedIndex = index);

  KeyEventResult _navigate(KeyEvent event, int count) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;
    final next = (_selectedIndex + direction).clamp(0, count - 1);
    if (next != _selectedIndex) _select(next);
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<_CameraData>(
      future: _cameraData,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: Text(
              'Loading camera poses…',
              style: TextStyle(color: _cream),
            ),
          );
        }
        final data = snapshot.data;
        if (data == null || data.model.poses.isEmpty) {
          return const Center(
            child: Text(
              'Camera poses could not be read.',
              style: TextStyle(color: _cream),
            ),
          );
        }
        return Focus(
          focusNode: _focus,
          onKeyEvent: (_, event) => _navigate(event, data.model.poses.length),
          onFocusChange: (_) => setState(() {}),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _focus.requestFocus(),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: _focus.hasFocus ? Border.all(color: _accent) : null,
              ),
              child: _dashboard(data),
            ),
          ),
        );
      },
    );
  }

  Widget _dashboard(_CameraData data) {
    final model = data.model;
    final turn = data.turn;
    final count = model.poses.length;
    final summary = turn != null
        ? '$count camera poses from video'
        : widget.turntable
        ? '$count turntable camera poses'
        : data.photos >= count
        ? '$count of ${data.photos} photos registered'
        : '$count registered photos';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 20,
          runSpacing: 8,
          children: [
            Text(summary, style: const TextStyle(color: _cream, fontSize: 17)),
            if (turn != null)
              Text(
                '${turn.tilt.toStringAsFixed(1)}° to disk axis',
                style: const TextStyle(color: _muted),
              ),
            Text(
              model.points == null
                  ? 'Sparse point count unavailable'
                  : '${groupThousands(model.points!)} sparse points',
              style: const TextStyle(color: _muted),
            ),
            Text(
              model.error == null
                  ? 'Reprojection error unavailable'
                  : 'Median point error ${model.error!.toStringAsFixed(2)} px',
              style: const TextStyle(color: _muted),
            ),
          ],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final map = _map(model.poses, turn);
            final frame = _frame(model, turn);
            if (constraints.maxWidth < 620) {
              return Column(children: [map, const SizedBox(height: 14), frame]);
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: map),
                const SizedBox(width: 14),
                Expanded(child: frame),
              ],
            );
          },
        ),
        if (widget.turntable && count >= 2) ...[
          const SizedBox(height: 14),
          CameraPairCheckView(
            model: model,
            outputFolder: widget.outputFolder,
            toolDirectory: widget.toolDirectory,
            angles: turn?.angles,
            selected: _selectedIndex,
            onSelect: _select,
          ),
        ],
      ],
    );
  }

  Widget _map(List<ColmapPose> poses, _Turn? turn) {
    final painter = _CameraMap(
      poses: poses,
      selected: _selectedIndex,
      side: _side,
      turntable: widget.turntable,
    );
    return _panel([
      Row(
        children: [
          _viewButton(widget.turntable ? 'Top view' : 'XY view', false),
          const SizedBox(width: 6),
          _viewButton(widget.turntable ? 'Side view' : 'XZ view', true),
        ],
      ),
      SizedBox(
        height: 240,
        child: LayoutBuilder(
          builder: (context, constraints) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (event) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              final points = painter.screenPositions(size);
              var nearest = 14.0;
              int? index;
              for (var i = 0; i < points.length; i++) {
                final distance = (event.localPosition - points[i]).distance;
                if (distance < nearest) {
                  nearest = distance;
                  index = i;
                }
              }
              if (index != null) _select(index);
            },
            child: CustomPaint(painter: painter, size: Size.infinite),
          ),
        ),
      ),
      if (turn != null) ...[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Step to next frame', style: TextStyle(color: _cream)),
            Text(
              '${turn.gaps[_selectedIndex].toStringAsFixed(1)}°',
              style: const TextStyle(color: _selected),
            ),
          ],
        ),
        const SizedBox(height: 5),
        SizedBox(
          width: double.infinity,
          height: 52,
          child: CustomPaint(painter: _AngleGaps(turn.gaps, _selectedIndex)),
        ),
        Text(
          'Largest step ${turn.gaps.reduce(math.max).toStringAsFixed(1)}°',
          style: const TextStyle(color: _muted),
        ),
      ],
    ]);
  }

  Widget _viewButton(String label, bool side) {
    return ChoiceChip(
      label: Text(label),
      selected: _side == side,
      onSelected: (_) => setState(() => _side = side),
    );
  }

  Widget _frame(ColmapCameraModel model, _Turn? turn) {
    final pose = model.poses[_selectedIndex];
    final camera = model.intrinsics[pose.cameraId];
    final scaled = calibratedCameraFrame(
      path.join(widget.outputFolder, 'temp', 'images_scaled'),
      pose.name,
    );
    final photo =
        scaled ?? calibratedCameraFrame(widget.sourceFolder, pose.name);
    final canMark = scaled != null && camera?.principalPoint != null;
    final count = model.poses.length;
    return _panel([
      Text(pose.name, style: const TextStyle(color: _cream, fontSize: 17)),
      if (turn != null)
        Text(
          'Rotation ${turn.angles[_selectedIndex].toStringAsFixed(1)}°',
          style: const TextStyle(color: _muted),
        ),
      const SizedBox(height: 8),
      AspectRatio(
        aspectRatio: camera == null ? 16 / 9 : camera.width / camera.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Colors.black26,
              child: photo == null
                  ? _missingPhoto
                  : Image.file(
                      photo,
                      key: ValueKey(photo.path),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => _missingPhoto,
                    ),
            ),
            if (canMark)
              IgnorePointer(
                child: CustomPaint(painter: _PrincipalPoint(camera!)),
              ),
          ],
        ),
      ),
      if (canMark)
        const Text(
          '+ Principal point   ○ Image center',
          style: TextStyle(color: _muted),
        ),
      Row(
        children: [
          IconButton(
            tooltip: 'Previous camera',
            onPressed: _selectedIndex == 0
                ? null
                : () => _select(_selectedIndex - 1),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Text(
              '${_selectedIndex + 1} / $count',
              textAlign: TextAlign.center,
              style: const TextStyle(color: _cream),
            ),
          ),
          IconButton(
            tooltip: 'Next camera',
            onPressed: _selectedIndex + 1 == count
                ? null
                : () => _select(_selectedIndex + 1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
      if (camera != null)
        Text(
          '${camera.model}  ·  ${camera.width} × ${camera.height}',
          style: const TextStyle(color: _muted),
        ),
      if (camera?.fx != null)
        Text(
          'Focal length ${camera!.fx!.toStringAsFixed(1)} × ${camera.fy!.toStringAsFixed(1)} px',
          style: const TextStyle(color: _muted),
        ),
      if (camera?.principalPoint case (final x, final y))
        Text(
          'Principal point (${x.toStringAsFixed(1)}, ${y.toStringAsFixed(1)}) px',
          style: const TextStyle(color: _muted),
        ),
    ]);
  }
}

const _missingPhoto = Center(
  child: Text('Frame unavailable', style: TextStyle(color: _muted)),
);

Widget _panel(List<Widget> children) {
  return Container(
    decoration: BoxDecoration(
      color: _surface,
      border: Border.all(color: Colors.white12),
      borderRadius: BorderRadius.circular(8),
    ),
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

_Turn? _readTurn(String file, List<ColmapPose> poses) {
  try {
    final json = jsonDecode(File(file).readAsStringSync());
    if (json is! Map || poses.length < 2) return null;
    final values = json['angles_degrees'];
    final tilt = json['tilt_degrees'];
    if (values is! List ||
        values.length != poses.length ||
        tilt is! num ||
        !tilt.isFinite) {
      return null;
    }
    final angles = <double>[];
    for (var i = 0; i < poses.length; i++) {
      final expected = 'frame_${(i + 1).toString().padLeft(4, '0')}';
      final value = values[i];
      if (path.basenameWithoutExtension(poses[i].name) != expected ||
          value is! num ||
          !value.isFinite ||
          (i > 0 && value <= angles.last)) {
        return null;
      }
      angles.add(value.toDouble());
    }
    final closing = angles.first + 360 - angles.last;
    if (closing <= 0) return null;
    return (
      angles: angles,
      gaps: [
        for (var i = 1; i < angles.length; i++) angles[i] - angles[i - 1],
        closing,
      ],
      tilt: tilt.toDouble(),
    );
  } on Exception {
    return null;
  }
}

class _CameraMap extends CustomPainter {
  _CameraMap({
    required this.poses,
    required this.selected,
    required this.side,
    required this.turntable,
  });

  final List<ColmapPose> poses;
  final int selected;
  final bool side;
  final bool turntable;

  Offset _plane(List<double> vector) {
    if (side) return Offset(vector[0], -vector[2]);
    return turntable
        ? Offset(vector[1], -vector[0])
        : Offset(vector[0], -vector[1]);
  }

  (Offset, double) _fit(Size size) {
    final first = turntable ? Offset.zero : _plane(poses.first.center);
    var bounds = Rect.fromLTWH(first.dx, first.dy, 0, 0);
    for (final pose in poses) {
      final point = _plane(pose.center);
      bounds = bounds.expandToInclude(Rect.fromLTWH(point.dx, point.dy, 0, 0));
    }
    final width = math.max(bounds.width, 1e-9);
    final height = math.max(bounds.height, 1e-9);
    final scale =
        math.max(1.0, math.min(size.width, size.height) - 44) /
        math.max(width, height);
    return (size.center(Offset.zero) - bounds.center * scale, scale);
  }

  List<Offset> screenPositions(Size size) {
    final (origin, scale) = _fit(size);
    return [for (final pose in poses) origin + _plane(pose.center) * scale];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final (origin, scale) = _fit(size);
    final points = screenPositions(size);
    final grid = Paint()..color = Colors.white24;
    if (turntable) {
      if (side) {
        canvas.drawLine(
          Offset(12, origin.dy),
          Offset(size.width - 12, origin.dy),
          grid,
        );
        canvas.drawLine(
          Offset(origin.dx, 12),
          Offset(origin.dx, size.height - 12),
          grid,
        );
      } else {
        grid.style = PaintingStyle.stroke;
        canvas.drawCircle(
          origin,
          _plane(poses.first.center).distance * scale,
          grid,
        );
        canvas.drawLine(
          Offset(origin.dx - 6, origin.dy),
          Offset(origin.dx + 6, origin.dy),
          grid,
        );
        canvas.drawLine(
          Offset(origin.dx, origin.dy - 6),
          Offset(origin.dx, origin.dy + 6),
          grid,
        );
      }
    }
    final dots = Paint()..color = _accent;
    for (final point in points) {
      canvas.drawCircle(point, 2.8, dots);
    }
    final point = points[selected];
    final paint = Paint()
      ..color = _selected
      ..strokeWidth = 1.5;
    final direction = _plane(poses[selected].forward);
    if (direction.distance > 1e-8) {
      canvas.drawLine(
        point,
        point + direction * (22 / direction.distance),
        paint,
      );
    }
    canvas.drawCircle(point, 5.7, paint);
  }

  @override
  bool shouldRepaint(_CameraMap old) =>
      old.poses != poses ||
      old.side != side ||
      old.selected != selected ||
      old.turntable != turntable;
}

class _AngleGaps extends CustomPainter {
  _AngleGaps(this.gaps, this.selected);

  final List<double> gaps;
  final int selected;

  @override
  void paint(Canvas canvas, Size size) {
    final max = gaps.reduce(math.max);
    final gain = (size.height - 5) / max;
    final step = size.width / gaps.length;
    final paint = Paint()
      ..color = _accent
      ..strokeWidth = math.max(1, step * .58);
    for (var i = 0; i < gaps.length; i++) {
      paint.color = i == selected ? _selected : _accent;
      final x = step * (i + .5);
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, size.height - gaps[i] * gain),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_AngleGaps old) =>
      old.gaps != gaps || old.selected != selected;
}

class _PrincipalPoint extends CustomPainter {
  _PrincipalPoint(this.camera);

  final ColmapIntrinsics camera;

  @override
  void paint(Canvas canvas, Size size) {
    final principal = camera.principalPoint;
    if (principal == null) return;
    final point = Offset(
      size.width * principal.$1 / camera.width,
      size.height * principal.$2 / camera.height,
    );
    final paint = Paint()
      ..color = _selected
      ..strokeWidth = 2;
    canvas.drawLine(
      point - const Offset(7, 0),
      point + const Offset(7, 0),
      paint,
    );
    canvas.drawLine(
      point - const Offset(0, 7),
      point + const Offset(0, 7),
      paint,
    );
    paint
      ..color = _accent
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(size.center(Offset.zero), 6, paint);
  }

  @override
  bool shouldRepaint(_PrincipalPoint old) => old.camera != camera;
}
