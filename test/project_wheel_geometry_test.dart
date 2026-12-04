import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_photogrammetry_gui/projects/wheel_geometry_settings.dart';
import 'package:simple_photogrammetry_gui/utils/wheel_geometry.dart';

void main() {
  testWidgets(
    'loads the factory specification and starts clipping without measurements',
    (tester) async {
      final project = Directory.systemTemp.createTempSync('spg-wheel-label-');
      addTearDown(() => project.deleteSync(recursive: true));
      WheelGeometry? requested;
      Widget settings() => MaterialApp(
        home: Scaffold(
          body: WheelGeometrySettings(
            projectPath: project.path,
            enabled: true,
            onFit: (geometry) => requested = geometry,
          ),
        ),
      );
      await tester.pumpWidget(settings());
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Wheel size (in)'),
        '17x8,0',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Offset (ET, mm)'),
        'ET+24',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Bolt pattern'),
        '4×100 мм',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Source'),
        'По заводской наклейке',
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Save rim dimensions'));
        for (
          var i = 0;
          i < 20 && WheelGeometry.read(project.path) == null;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(settings());

      expect(find.text('17×8.0 · ET+24 mm · 4×100'), findsOneWidget);
      expect(find.text('По заводской наклейке'), findsOneWidget);
      await tester.tap(find.text('Fit rim and refine masks'));
      expect(requested?.pcd, 100);
      expect(requested?.hasMeasurements, isFalse);
      final fit = Directory(requested!.fitDirectory(project.path))
        ..createSync(recursive: true);
      File('${fit.path}/preview.png').createSync();
      File('${fit.path}/report.json')
          .writeAsStringSync('{"envelope_mode":"axial"}');
      await tester.pumpWidget(settings());
      expect(find.text('Preview fitted masks'), findsOneWidget);
      requested = null;
      await tester.tap(find.text('Refit rim and refine masks'));
      expect(requested?.pcd, 100);
    },
  );

  testWidgets(
    'project Settings saves measured dimensions before fitting masks',
    (tester) async {
      final project = Directory.systemTemp.createTempSync(
        'spg-wheel-settings-',
      );
      addTearDown(() => project.deleteSync(recursive: true));
      WheelGeometry? requested;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WheelGeometrySettings(
              projectPath: project.path,
              enabled: true,
              onFit: (geometry) => requested = geometry,
            ),
          ),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Outside diameter (mm)'),
        '460',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Overall width (mm)'),
        '228,5',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Bolt pattern'),
        '114.3',
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Save rim dimensions'));
        for (
          var i = 0;
          i < 20 && WheelGeometry.read(project.path) == null;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fit rim and refine masks'));

      final saved = WheelGeometry.read(project.path);
      expect(saved?.outsideDiameter, 460);
      expect(saved?.overallWidth, 228.5);
      expect(saved?.pcd, 114.3);
      expect(
        requested?.fitDirectory(project.path),
        saved?.fitDirectory(project.path),
      );
    },
  );

  test('a PCD outside the rim is rejected', () {
    expect(
      () => WheelGeometry.fromText('460', '228', '500'),
      throwsFormatException,
    );
  });

  test(
    'loads the saved rim fit from a project with only legacy measurements',
    () {
      final project = Directory.systemTemp.createTempSync('spg-wheel-legacy-');
      addTearDown(() => project.deleteSync(recursive: true));
      File('${project.path}/$wheelGeometryFileName').writeAsStringSync(
        '{"outside_diameter_mm":460,"overall_width_mm":228,"pcd_mm":114.3}',
      );
      final fit = Directory('${project.path}/temp/wheel_fits/460.0x228.0-114.3')
        ..createSync(recursive: true);
      File('${fit.path}/preview.png').createSync();
      File('${fit.path}/report.json')
          .writeAsStringSync('{"tilt_degrees":44.5}');

      final saved = WheelGeometry.read(project.path);
      expect(saved?.hasMeasurements, isTrue);
      expect(saved?.boltPattern, '114.3');
      expect(saved?.fitReport(project.path)?['tilt_degrees'], 44.5);
    },
  );
}
