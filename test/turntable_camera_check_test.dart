import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_photogrammetry_gui/projects/camera_pair_check_view.dart';
import 'package:simple_photogrammetry_gui/utils/colmap_cameras.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_camera_check.dart';

void main() {
  test(
    'the worst pair uses p90 and only compares pairs with measured errors',
    () {
      final report = CameraPairReport.decode('''
      {"pairs":[
        {"first":0,"second":2,"tracks":21,"p50":2.0,"p90":5.0,"matches":[]},
        {"first":1,"second":3,"tracks":9,"p50":null,"p90":null,"matches":[]},
        {"first":2,"second":0,"tracks":25,"p50":1.0,"p90":8.0,"matches":[]},
        {"first":3,"second":1,"tracks":0,"p50":null,"p90":null,
          "missing_frame":true,"matches":[]}
      ]}
    ''', frames: 4);
      expect(report.worst?.first, 2);
      expect(report.worst?.p90, 8);
      expect(report.pairs[1].p90, isNull);
      expect(report.pairs[3].missingFrame, isTrue);
    },
  );

  testWidgets('shows the two frames of the worst measured pair', (
    tester,
  ) async {
    const rotation = [
      [1.0, 0.0, 0.0],
      [0.0, 1.0, 0.0],
      [0.0, 0.0, 1.0],
    ];
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CameraPairCheckView(
            model: const ColmapCameraModel(
              [
                ColmapPose('frame_0001.png', 1, [0, 0, 1], rotation),
                ColmapPose('frame_0002.png', 1, [1, 0, 1], rotation),
                ColmapPose('frame_0003.png', 1, [0, 1, 1], rotation),
              ],
              {},
              0,
              null,
            ),
            outputFolder: '/missing',
            toolDirectory: null,
            angles: null,
            selected: selected,
            onSelect: (value) => selected = value,
            check: _FixedCheck(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Check camera poses'));
    await tester.pumpAndSettle();
    expect(find.text('Epipolar error (px)'), findsOneWidget);
    await tester.tap(find.text('Show worst pair'));
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(find.text('frame_0002.png'), findsOneWidget);
    expect(find.text('frame_0003.png'), findsOneWidget);
    expect(
      find.text('Frames 2 → 3 · 22 tracks · Median 3.0 px · P90 9.0 px'),
      findsOneWidget,
    );
  });
}

class _FixedCheck extends TurntableCameraCheck {
  @override
  Future<CameraPairReport> run({
    required ColmapCameraModel model,
    required String outputFolder,
    required String? toolDirectory,
    required List<double>? angles,
  }) async => CameraPairReport.decode('''
    {"pairs":[
      {"first":0,"second":1,"tracks":20,"p50":2.0,"p90":5.0,"matches":[]},
      {"first":1,"second":2,"tracks":22,"p50":3.0,"p90":9.0,"matches":[]}
    ]}
  ''', frames: model.poses.length);
}
