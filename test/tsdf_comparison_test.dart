import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/project_stage_view.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/utils/tsdf_comparison.dart';

void main() {
  testWidgets('TSDF provides a build action before a preview exists', (
    tester,
  ) async {
    var fired = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectStageView(
            stage: ProjectStage.tsdf,
            outputPath: '',
            record: null,
            onBuildTsdfComparison: () => fired++,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Build TSDF comparison'));
    expect(fired, 1);
  });

  test('TSDF comparison discovers only a complete published pair', () {
    final root = Directory.systemTemp.createTempSync('spg-tsdf-review-');
    addTearDown(() => root.deleteSync(recursive: true));
    const name = 'tsdf-review-1234567890abcdef1234567890abcdef';
    final pair = Directory(path.join(root.path, 'experiments', name))
      ..createSync(recursive: true);
    final legacy = File(path.join(root.path, 'experiments', 'tsdf.ply'))
      ..writeAsStringSync('original');
    final manifest = File(
      path.join(root.path, 'experiments', 'tsdf-comparison.json'),
    );
    File(path.join(pair.path, 'baseline.ply')).writeAsStringSync('baseline');
    manifest.writeAsStringSync(jsonEncode({'generation': name}));

    expect(tsdfComparison(root.path), isNull);
    File(path.join(pair.path, 'protected.ply')).writeAsStringSync('protected');
    expect(tsdfComparison(root.path)?.baseline.readAsStringSync(), 'baseline');
    expect(
      tsdfComparison(root.path)?.protected.readAsStringSync(),
      'protected',
    );
    expect(legacy.readAsStringSync(), 'original');

    manifest.writeAsStringSync(jsonEncode({'generation': '../'}));
    expect(tsdfComparison(root.path), isNull);
  });
}
