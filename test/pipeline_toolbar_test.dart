import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/TitleBar/TitleBar.dart';
import 'package:simple_photogrammetry_gui/main.dart' show gpu_cpu_type;
import 'package:simple_photogrammetry_gui/projects/project_library.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/scanningScreenModel.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/scanningScreenView.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

class _ToolbarTestModel extends ScanningScreenModel {
  bool resumed = false;

  @override
  Future<bool> checkDependencies(dynamic view) async => true;

  @override
  Future<void> scanningProcess(
    dynamic view,
    String imagesPath,
    String outputPath,
    int qualityLevel,
    bool photogrammetry_or_splat, {
    bool resume = false,
    String? matching,
    bool singleCamera = false,
    bool turntable = false,
  }) async {
    resumed = resume;
    view.setState(() => view.status = 'Reconstructing');
  }
}

void main() {
  testWidgets('the window title is centered across the whole window', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TitleBar())));

    final title = find.text('Simple Photogrammetry Gui');
    final window = find.byType(Scaffold);
    expect(tester.getCenter(title).dx, tester.getCenter(window).dx);
  });

  testWidgets('pipeline actions share the Settings and About toolbar', (
    tester,
  ) async {
    if (Platform.isMacOS) {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    }
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger = tester.binding.defaultBinaryMessenger;
    const windowChannel = MethodChannel('window_manager');
    messenger.setMockMethodCallHandler(windowChannel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(windowChannel, null));
    final originalGpuType = gpu_cpu_type;
    gpu_cpu_type = 'cuda';
    addTearDown(() => gpu_cpu_type = originalGpuType);

    final project = Directory.systemTemp.createTempSync('spg-toolbar-');
    addTearDown(() => project.deleteSync(recursive: true));
    final photo = File(
      path.join(project.path, 'temp', 'images_scaled', '01.png'),
    );
    final mask = File(path.join(maskDirectory(project.path), '01.png.png'));
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0'
      'lEQVR42mP8/x8AAwMCAO+aP1sAAAAASUVORK5CYII=',
    );
    for (final file in [photo, mask]) {
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(png);
    }
    writeJobFileSync(
      File(path.join(project.path, jobFileName)),
      JobRecord(
        images: photo.parent.path,
        splat: false,
        turntable: true,
        quality: 1,
        matching: 'sequential_matcher',
        overlap: '30',
        meshing: 'poissonrecon',
        splatSteps: '30000',
        failed: jobPrepare,
      ),
    );
    SharedPreferences.setMockInitialValues({
      projectFoldersKey: [project.path],
    });
    final model = _ToolbarTestModel();
    await tester.pumpWidget(MaterialApp(home: ScanningScreenView(model)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(path.basename(project.path)));
    await tester.pumpAndSettle();

    expect(find.text('Projects'), findsOneWidget);
    final sourcesBefore = tester.getCenter(find.text('Sources')).dx;
    await tester.tap(find.byTooltip('Hide projects'));
    await tester.pumpAndSettle();
    expect(find.text(path.basename(project.path)), findsNothing);
    expect(tester.getCenter(find.text('Sources')).dx, lessThan(sourcesBefore));
    await tester.tap(find.byTooltip('Show projects'));
    await tester.pumpAndSettle();
    expect(find.text(path.basename(project.path)), findsOneWidget);

    final rowCenter = tester.getCenter(find.byTooltip('About')).dy;
    expect(tester.getCenter(find.byTooltip('Settings')).dy, rowCenter);
    for (final label in [
      'Start',
      'Retry from the failed step',
      'Start over',
      'Rebuild after masks',
      'GPU',
    ]) {
      expect(tester.getCenter(find.text(label)).dy, closeTo(rowCenter, 1));
    }

    await tester.tap(find.text('Retry from the failed step'));
    await tester.pumpAndSettle();
    expect(model.resumed, isTrue);
    expect(tester.getCenter(find.text('Stop')).dy, closeTo(rowCenter, 1));
    expect(find.text('Start'), findsNothing);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(find.text('Really Stop?'), findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(find.text('Really Stop?'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
