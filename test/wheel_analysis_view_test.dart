import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/wheel_analysis_view.dart';
import 'package:simple_photogrammetry_gui/utils/wheel_analysis.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the application bundles the wheel analysis scripts', () async {
    for (final file in [wheelAnalysisEntry, ...wheelAnalysisModules]) {
      expect(await rootBundle.loadString('python/$file'), isNotEmpty);
    }
  });

  testWidgets('wheel analysis opens the report for the current Dense cloud', (
    tester,
  ) async {
    final project = Directory.systemTemp.createTempSync('spg-wheel-analysis-');
    addTearDown(() => project.deleteSync(recursive: true));
    final cloud = File(path.join(project.path, 'temp', 'model_dense.ply'));
    cloud.parent.createSync();
    cloud.writeAsStringSync('original cloud');
    WheelAnalysis? requested;
    Widget view() => MaterialApp(
      home: Scaffold(
        body: WheelAnalysisView(
          project: project.path,
          onAnalyze: (mode) => requested = mode,
        ),
      ),
    );

    await tester.pumpWidget(view());
    await tester.tap(find.text('Analyze rim profile'));
    expect(requested, WheelAnalysis.rim);

    final output = Directory(WheelAnalysis.rim.directory(project.path)!)
      ..createSync(recursive: true);
    File(path.join(output.path, 'report.json')).writeAsStringSync(
      '{"holdouts":[{"azimuth_degrees":[30,80],"geomdl":{"abs_axial_p90":0.03},"linear":{"abs_axial_p90":0.04}}]}',
    );
    File(path.join(output.path, 'rim.ply')).writeAsStringSync('ply');
    File(path.join(output.path, 'profile.png')).writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==',
      ),
    );
    await tester.pumpWidget(view());
    expect(find.text('Preview rim surface'), findsOneWidget);
    expect(find.textContaining('0.0300'), findsOneWidget);

    cloud.setLastModifiedSync(
      cloud.lastModifiedSync().add(const Duration(seconds: 2)),
    );
    await tester.pumpWidget(view());
    expect(find.text('Preview rim surface'), findsNothing);
    expect(find.text('Analyze rim profile'), findsOneWidget);
  });
}
