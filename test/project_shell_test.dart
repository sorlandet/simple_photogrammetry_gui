import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
// The platform store lets the test simulate a change outside the Dart cache.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:simple_photogrammetry_gui/projects/new_project.dart';
import 'package:simple_photogrammetry_gui/projects/project_library.dart';
import 'package:simple_photogrammetry_gui/projects/project_list.dart';
import 'package:simple_photogrammetry_gui/projects/project_stage_tabs.dart';
import 'package:simple_photogrammetry_gui/projects/project_stage_view.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/projects/project_video.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

/// A 1×1 JPEG. The thumbnail test decodes a real file.
const _tinyJpeg = <int>[
  0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, //
  0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xDB, 0x00, 0x43, //
  0x00, 0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08, 0x07, 0x07, 0x07, 0x09, //
  0x09, 0x08, 0x0A, 0x0C, 0x14, 0x0D, 0x0C, 0x0B, 0x0B, 0x0C, 0x19, 0x12, //
  0x13, 0x0F, 0x14, 0x1D, 0x1A, 0x1F, 0x1E, 0x1D, 0x1A, 0x1C, 0x1C, 0x20, //
  0x24, 0x2E, 0x27, 0x20, 0x22, 0x2C, 0x23, 0x1C, 0x1C, 0x28, 0x37, 0x29, //
  0x2C, 0x30, 0x31, 0x34, 0x34, 0x34, 0x1F, 0x27, 0x39, 0x3D, 0x38, 0x32, //
  0x3C, 0x2E, 0x33, 0x34, 0x32, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, //
  0x00, 0x01, 0x01, 0x01, 0x11, 0x00, 0xFF, 0xC4, 0x00, 0x14, 0x00, 0x01, //
  0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, //
  0x00, 0x00, 0x00, 0x09, 0xFF, 0xC4, 0x00, 0x14, 0x10, 0x01, 0x00, 0x00, //
  0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, //
  0x00, 0x00, 0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00, //
  0x7F, 0x00, 0xFF, 0xD9,
];

JobRecord _record({
  required String images,
  bool splat = false,
  bool turntable = false,
  String? completed,
  String? failed,
  String splatSteps = '30000',
}) {
  return JobRecord(
    images: images,
    splat: splat,
    turntable: turntable,
    quality: 1,
    matching: 'exhaustive_matcher',
    overlap: '30',
    meshing: 'poissonrecon',
    splatSteps: splatSteps,
    completed: completed,
    failed: failed,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a project name comes from the photo folder', () {
    expect(projectNameFromSource('/photos/castle'), 'castle');
    expect(projectNameFromSource('/photos/a:b<c'), 'abc');
    expect(projectNameFromSource('/photos/shots.'), 'shots');
    expect(projectNameFromSource('/photos/...'), 'Project');
    expect(projectNameFromSource('/photos/CON'), 'CON_');
  });

  test('the next project gets the next free suffix', () async {
    final root = await Directory.systemTemp.createTemp('spg-new-project');
    addTearDown(() => root.delete(recursive: true));
    final source = path.join(root.path, 'castle photos');

    String choose() => projectPathFor(
      documentsPath: root.path,
      sourceFolder: source,
      exists: (candidate) => Directory(candidate).existsSync(),
    );

    final first = choose();
    expect(
      first,
      path.join(root.path, 'Simple Photogrammetry', 'castle photos'),
    );
    final created = await createProjectDirectory(first);
    expect(Directory(created).existsSync(), isTrue);
    expect(
      File(path.join(created, 'temp', 'database.db')).existsSync(),
      isFalse,
    );

    expect(path.basename(choose()), 'castle photos-2');
    await createProjectDirectory(choose());
    expect(path.basename(choose()), 'castle photos-3');
  });

  test('opening a folder again moves it to the top', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await loadProjectFolders(), isEmpty);
    expect(await rememberProjectFolder('/jobs/castle'), ['/jobs/castle']);
    expect(await rememberProjectFolder('/jobs/wheel'), [
      '/jobs/wheel',
      '/jobs/castle',
    ]);
    expect(await rememberProjectFolder('/jobs/castle'), [
      '/jobs/castle',
      '/jobs/wheel',
    ]);
  });

  test('reloading projects sees folders added outside the app', () async {
    SharedPreferences.setMockInitialValues({
      projectFoldersKey: ['/jobs/wheel'],
    });
    final prefs = await SharedPreferences.getInstance();
    await SharedPreferencesStorePlatform.instance.setValue(
      'StringList',
      'flutter.$projectFoldersKey',
      ['/jobs/imported', '/jobs/wheel'],
    );

    expect(prefs.getStringList(projectFoldersKey), ['/jobs/wheel']);
    expect(await loadProjectFolders(), ['/jobs/imported', '/jobs/wheel']);
  });

  test('opening projects keeps a folder imported outside the app', () async {
    SharedPreferences.setMockInitialValues({
      projectFoldersKey: ['/jobs/wheel'],
    });
    await SharedPreferences.getInstance();
    await SharedPreferencesStorePlatform.instance.setValue(
      'StringList',
      'flutter.$projectFoldersKey',
      ['/jobs/imported', '/jobs/wheel'],
    );

    await Future.wait([
      rememberProjectFolder('/jobs/castle'),
      rememberProjectFolder('/jobs/wheel'),
    ]);

    expect(await loadProjectFolders(), [
      '/jobs/wheel',
      '/jobs/castle',
      '/jobs/imported',
    ]);
  });

  test('the tab set stays fixed for the mode', () {
    expect(stagesFor(splat: false).map(stageLabel), [
      'Settings',
      'Sources',
      'Cameras',
      'Dense',
      'Mesh',
      'Texture',
      'Status',
    ]);
    expect(stagesFor(splat: true).map(stageLabel), [
      'Settings',
      'Sources',
      'Cameras',
      'Splat',
      'Status',
    ]);
    expect(stagesFor(splat: false, turntable: true).map(stageLabel), [
      'Settings',
      'Sources',
      'Cameras',
      'Dense',
      'TSDF',
      'Mesh',
      'Texture',
      'Status',
    ]);
    expect(
      stagesFor(splat: true, turntable: true).map(stageLabel),
      isNot(contains('TSDF')),
    );
    expect(
      followedStageIndex(splat: false, record: null, nextStep: null),
      stagesFor(splat: false).indexOf(ProjectStage.settings),
    );
  });

  testWidgets('turntable tabs show their technologies and remain selectable', (
    tester,
  ) async {
    final stages = stagesFor(splat: false, turntable: true);
    final controller = TabController(length: stages.length, vsync: tester);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectStageTabs(
            controller: controller,
            stages: stages,
            turntable: true,
            meshing: 'poissonrecon',
          ),
        ),
      ),
    );

    final dense = find.widgetWithText(Tab, 'Dense');
    expect(
      find.descendant(of: dense, matching: find.text('OpenMVS')),
      findsOneWidget,
    );
    final tsdf = find.widgetWithText(Tab, 'TSDF');
    expect(
      find.descendant(of: tsdf, matching: find.text('PCL · Experiment')),
      findsOneWidget,
    );
    expect(find.text('OpenCV · SciPy'), findsOneWidget);
    expect(find.text('PoissonRecon'), findsOneWidget);
    await tester.ensureVisible(tsdf);
    await tester.pumpAndSettle();
    await tester.tap(find.text('TSDF'));
    await tester.pumpAndSettle();
    expect(stages[controller.index], ProjectStage.tsdf);
  });

  test('a running job is followed at its current stage', () {
    final record = _record(images: '/photos', completed: jobOpenmvs);
    expect(
      followedStageIndex(splat: false, record: record, nextStep: jobDense),
      stagesFor(splat: false).indexOf(ProjectStage.dense),
    );
    expect(
      followedStageIndex(splat: false, record: record, nextStep: null),
      stagesFor(splat: false).indexOf(ProjectStage.cameras),
    );
  });

  test(
    'a mesh awaiting texturing opens Mesh and a finished job opens Texture',
    () {
      final stages = stagesFor(splat: false);
      final meshed = _record(images: '/photos', completed: jobDecimate);
      final textured = _record(images: '/photos', completed: jobTexture);
      final pendingIndex = followedStageIndex(
        splat: false,
        record: meshed,
        nextStep: jobTexture,
      );
      final doneIndex = followedStageIndex(splat: false, record: textured);

      expect(stages[pendingIndex], ProjectStage.mesh);
      expect(stages[doneIndex], ProjectStage.texture);
    },
  );

  test(
    'the Cameras stage shows the saved turntable model in either format',
    () async {
      final root = await Directory.systemTemp.createTemp('spg-stage-');
      addTearDown(() => root.delete(recursive: true));
      final sparse = Directory(path.join(root.path, 'temp', 'sparse', '0'))
        ..createSync(recursive: true);
      final record = _record(
        images: '/photos',
        completed: jobAlign,
        turntable: true,
      );

      String cameras() => describeStage(
        stage: ProjectStage.cameras,
        outputPath: root.path,
        record: record,
      ).message;

      for (final format in ['txt', 'bin']) {
        for (final table in ['cameras', 'images', 'points3D']) {
          File(path.join(sparse.path, '$table.$format'))
              .writeAsStringSync('data');
        }
        expect(cameras(), 'Ready · images.$format');
      }
    },
  );

  test(
    'a missing stage says it has not run, and a failure names the step',
    () async {
      final root = await Directory.systemTemp.createTemp('spg-stage-');
      addTearDown(() => root.delete(recursive: true));
      final images = Directory(path.join(root.path, 'photos'))..createSync();
      await File(path.join(images.path, 'a.jpg')).writeAsString('a');
      final record = _record(
        images: images.path,
        completed: jobOpenmvs,
        failed: jobDense,
      );

      final sources = describeStage(
        stage: ProjectStage.sources,
        outputPath: root.path,
        record: record,
      );
      expect(sources.message, '1 photo in photos.');
      expect(sources.entries, ['a.jpg']);
      expect(
        describeStage(
          stage: ProjectStage.sources,
          outputPath: root.path,
          imageFolder: path.join(root.path, 'gone'),
        ).message,
        'No photos in gone.',
      );

      await File(path.join(images.path, 'frame_10.jpg')).writeAsString('c');
      await File(path.join(images.path, 'frame_2.jpg')).writeAsString('b');
      expect(
        describeStage(
          stage: ProjectStage.sources,
          outputPath: root.path,
          record: record,
        ).entries,
        ['a.jpg', 'frame_2.jpg', 'frame_10.jpg'],
      );

      expect(
        describeStage(
          stage: ProjectStage.dense,
          outputPath: root.path,
          record: record,
        ).message,
        'It failed during dense reconstruction.',
      );
      expect(
        describeStage(
          stage: ProjectStage.mesh,
          outputPath: root.path,
          record: record,
        ).message,
        'This stage has not run.',
      );
      expect(
        describeStage(
          stage: ProjectStage.masks,
          outputPath: root.path,
          record: record,
        ).message,
        'No masks yet.',
      );

      final masks = Directory(maskDirectory(root.path))
        ..createSync(recursive: true);
      await File(path.join(masks.path, 'frame_0001.jpg.png'))
          .writeAsString('m');
      final described = describeStage(
        stage: ProjectStage.masks,
        outputPath: root.path,
        record: record,
      );
      expect(described.message, '1 mask.');
      expect(described.entries, ['frame_0001.jpg.png']);
    },
  );

  test('a present result says it is ready', () async {
    final root = await Directory.systemTemp.createTemp('spg-ready-');
    addTearDown(() => root.delete(recursive: true));
    await File(path.join(root.path, 'textured.obj')).writeAsString('o');
    final record = _record(images: '/photos', completed: jobTexture);
    expect(
      describeStage(
        stage: ProjectStage.texture,
        outputPath: root.path,
        record: record,
      ).message,
      'Ready · textured.obj',
    );
  });

  testWidgets('a source photo opens larger', (tester) async {
    // File IO started inside a widget test never completes. runAsync leaves
    // the fake clock so the temp files can be written.
    late final Directory root;
    late final Directory images;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('spg-thumbs-');
      images = Directory(path.join(root.path, 'images'))..createSync();
      await File(path.join(images.path, 'frame_2.jpg')).writeAsBytes(_tinyJpeg);
      await File(path.join(images.path, 'frame_10.jpg'))
          .writeAsBytes(_tinyJpeg);
    });
    addTearDown(() => root.delete(recursive: true));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectStageView(
            stage: ProjectStage.sources,
            outputPath: root.path,
            record: _record(images: images.path),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('2 photos in images.'), findsOneWidget);
    expect(find.text('frame_2.jpg'), findsOneWidget);

    await tester.tap(find.text('frame_2.jpg'));
    await tester.pump();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('frame_2.jpg'), findsNWidgets(2));
  });

  testWidgets('Sources shows the input video, photos and masks', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('spg-sources-');
    addTearDown(() => root.deleteSync(recursive: true));
    final images = Directory(path.join(root.path, 'images'))..createSync();
    final original = File(path.join(images.path, 'original.jpg'));
    final mask = File(path.join(maskDirectory(root.path), 'original.jpg.png'));
    for (final file in [original, mask]) {
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(_tinyJpeg);
    }
    final video = File(path.join(root.path, 'input.mp4'))..createSync();
    await tester.runAsync(
      () => writeProjectVideo(
        root.path,
        videoPath: video.path,
        frames: 72,
        stepDegrees: 5,
        analysisJson: jsonEncode({
          'period_seconds': 7.77,
          'turn_degrees': 443,
          'tilt_degrees': 46.2,
          'roll_degrees': 0.03,
          'selections': {},
          'frame_angles_degrees': [0, 5],
        }),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectStageView(
            stage: ProjectStage.sources,
            outputPath: root.path,
            record: _record(images: images.path, turntable: true),
          ),
        ),
      ),
    );

    expect(find.text('input.mp4'), findsOneWidget);
    expect(find.text('Open video'), findsOneWidget);
    expect(find.text('7.77 s'), findsOneWidget);
    expect(find.text('46.2°'), findsOneWidget);
    expect(find.text('72 photos · every 5°'), findsOneWidget);

    await tester.tap(find.text('Images'));
    await tester.pumpAndSettle();
    expect(find.text('original.jpg'), findsOneWidget);
    expect(
      find.text('Turntable · one full revolution · 360° ÷ 5° = 72 photos'),
      findsOneWidget,
    );
    await tester.tap(find.text('Masks'));
    await tester.pumpAndSettle();
    expect(find.text('original.jpg.png'), findsOneWidget);
    expect(find.text('COLMAP'), findsNothing);
  });

  testWidgets('Masks shows the fitted set and can switch to the source masks', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('spg-mask-variants-');
    addTearDown(() => root.deleteSync(recursive: true));
    const name = 'frame_0001.png.png';
    final original = File(path.join(root.path, 'temp', 'image_masks', name));
    final fit = path.join(root.path, 'temp', 'wheel_fits', 'axial-no-pcd');
    final refined = File(path.join(fit, 'masks', name));
    for (final file in [
      original,
      refined,
      File(path.join(fit, 'preview.png')),
    ]) {
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(_tinyJpeg);
    }
    File(path.join(fit, 'report.json'))
        .writeAsStringSync('{"method":"rim_geometry"}');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectStageView(
            stage: ProjectStage.masks,
            outputPath: root.path,
            record: _record(
              images: path.join(root.path, 'images'),
              turntable: true,
            ),
          ),
        ),
      ),
    );
    String displayedMask() {
      final provider =
          tester.widget<Image>(find.byType(Image)).image as ResizeImage;
      return (provider.imageProvider as FileImage).file.path;
    }

    expect(displayedMask(), refined.path);
    await tester.tap(find.text('Original'));
    await tester.pumpAndSettle();
    expect(displayedMask(), original.path);
    await tester.tap(find.text('Rim-refined'));
    await tester.pumpAndSettle();
    expect(displayedMask(), refined.path);
  });

  test('a legacy video project shows the saved pose and frame selection', () {
    final root = Directory.systemTemp.createTempSync('spg-video-legacy-');
    addTearDown(() => root.deleteSync(recursive: true));
    File(path.join(root.path, 'project.json'))
        .writeAsStringSync('{"description":"capture.mov"}');
    File(path.join(root.path, 'turntable_capture.json')).writeAsStringSync(
      jsonEncode({
        'angles_degrees': List.generate(36, (index) => index * 10),
        'tilt_degrees': 45.5,
        'roll_degrees': 0.1,
      }),
    );

    final video = readProjectVideo(root.path)!;
    expect(video.name, 'capture.mov');
    expect(video.videoPath, isNull);
    expect(video.analysis, isNull);
    expect(video.tiltDegrees, 45.5);
    expect(video.rollDegrees, 0.1);
    expect(video.frames, 36);
    expect(video.stepDegrees, 10);
  });

  testWidgets('Cameras shows turntable coverage and selects a frame', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('spg-camera-tab-');
    addTearDown(() => root.deleteSync(recursive: true));
    final sparse = Directory(path.join(root.path, 'temp', 'sparse', '0'))
      ..createSync(recursive: true);
    final images = Directory(path.join(root.path, 'images'))..createSync();
    File(path.join(sparse.path, 'cameras.txt'))
        .writeAsStringSync('1 SIMPLE_PINHOLE 1280 720 1536 577 344\n');
    File(path.join(sparse.path, 'images.txt')).writeAsStringSync(
      '1 1 0 0 0 -1 0 -1 1 frame_0001.png\n\n'
      '2 1 0 0 0 0 -1 -1 1 frame_0002.png\n\n',
    );
    File(path.join(sparse.path, 'points3D.txt')).writeAsStringSync('# Empty\n');
    File(path.join(root.path, 'turntable_capture.json')).writeAsStringSync(
      '{"angles_degrees":[0,90],"tilt_degrees":45,"roll_degrees":0}',
    );
    void saveDatabase() {
      final colmap = Directory(path.join(root.path, 'temp', 'colmap_features'))
        ..createSync();
      File(path.join(colmap.path, 'database.db')).writeAsStringSync('database');
      final sparse = Directory(path.join(colmap.path, 'sparse'))..createSync();
      for (final name in ['cameras.bin', 'images.bin', 'points3D.bin']) {
        File(path.join(sparse.path, name)).writeAsBytesSync([1]);
      }
      File(path.join(colmap.path, 'report.json')).writeAsStringSync(
        jsonEncode({
          'images': 2,
          'keypoints': 150,
          'verified_pairs': 1,
          'verified_matches': 42,
          'points': 36,
          'observations': 72,
          'mean_reprojection_error': 1.25,
        }),
      );
    }

    void saveRefinement() {
      final refined = Directory(path.join(root.path, 'temp', 'colmap_refined'));
      final sparse = Directory(path.join(refined.path, 'sparse'))
        ..createSync(recursive: true);
      for (final name in ['cameras.txt', 'images.txt', 'points3D.txt']) {
        File(path.join(sparse.path, name)).writeAsStringSync('model');
      }
      File(path.join(refined.path, 'report.json'))
          .writeAsStringSync('{"guided_max_error_px":4,"tracks":21}');
    }

    var startedRefinedProject = false;

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => ProjectStageView(
                stage: ProjectStage.cameras,
                outputPath: root.path,
                record: _record(
                  images: images.path,
                  completed: jobAlign,
                  turntable: true,
                ),
                onBuildColmapDatabase: () => setState(saveDatabase),
                onRefineTurntablePoses: () => setState(saveRefinement),
                onStartRefinedProject: () => startedRefinedProject = true,
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 40; i++) {
        if (find.text('2 camera poses from video').evaluate().isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });

    expect(find.text('2 camera poses from video'), findsOneWidget);
    expect(find.text('Top view'), findsOneWidget);
    expect(find.text('0 sparse points'), findsOneWidget);
    expect(find.text('Reprojection error unavailable'), findsOneWidget);
    expect(find.text('frame_0001.png'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('frame_0001.png'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('frame_0002.png'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(find.text('frame_0001.png'), findsOneWidget);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('2 camera poses from video'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('frame_0002.png'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('frame_0002.png'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(find.text('frame_0001.png'), findsOneWidget);

    await tester.ensureVisible(find.byTooltip('Next camera'));
    await tester.tap(find.byTooltip('Next camera'));
    await tester.pump();
    expect(find.text('frame_0002.png'), findsOneWidget);
    expect(find.textContaining('90.0°'), findsWidgets);

    await tester.tap(find.text('COLMAP'));
    await tester.pumpAndSettle();
    expect(find.text('No COLMAP feature database yet.'), findsOneWidget);
    expect(find.text('Inspect 3D tracks'), findsNothing);
    await tester.tap(find.text('Build feature database'));
    await tester.pumpAndSettle();
    expect(find.text('database.db'), findsOneWidget);
    expect(find.text('Inspect 3D tracks'), findsOneWidget);
    expect(find.text('Keypoints'), findsOneWidget);
    expect(find.text('150'), findsOneWidget);
    expect(find.text('Verified matches'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('Sparse points'), findsOneWidget);
    expect(find.text('36'), findsOneWidget);
    final refine = find.text('Refine turntable poses');
    await tester.ensureVisible(refine);
    await tester.tap(refine);
    await tester.pumpAndSettle();
    final startRefined = find.text('Reconstruct with refined poses');
    await tester.ensureVisible(startRefined);
    await tester.tap(startRefined);
    expect(startedRefinedProject, isTrue);
    await tester.tap(find.text('Poses'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Previous camera'), findsOneWidget);
    expect(find.text('frame_0002.png'), findsOneWidget);
  });

  test('the row names the mode and the status from the job file', () async {
    final root = await Directory.systemTemp.createTemp('spg-row-');
    addTearDown(() => root.delete(recursive: true));
    expect(projectSubtitle(root.path), 'Not started');

    final images = Directory(path.join(root.path, 'photos'))..createSync();
    await File(path.join(images.path, 'a.jpg')).writeAsString('a');
    final scaled = Directory(path.join(root.path, 'temp', 'images_scaled'))
      ..createSync(recursive: true);
    await File(path.join(scaled.path, 'a.jpg')).writeAsString('a');
    writeJobFileSync(
      File(path.join(root.path, jobFileName)),
      _record(images: images.path, completed: jobPrepare),
    );

    expect(
      projectSubtitle(root.path),
      'Photogrammetry · Stopped during feature extraction',
    );
    expect(
      projectSubtitle(root.path, liveStatus: '7/10 Densifying Point Cloud'),
      '7/10 Densifying Point Cloud',
    );
  });

  testWidgets(
    'refresh shows an imported folder and keeps the selected project',
    (tester) async {
      var folders = ['/jobs/wheel'];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return ProjectList(
                  folders: folders,
                  selected: '/jobs/wheel',
                  subtitleFor: (_) => 'Not started',
                  onSelect: (_) {},
                  onNew: () {},
                  onOpen: () {},
                  onRefresh: () => setState(
                    () => folders = ['/jobs/imported', '/jobs/wheel'],
                  ),
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('imported'), findsNothing);
      await tester.tap(find.byTooltip('Refresh projects'));
      await tester.pumpAndSettle();

      expect(find.text('imported'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'wheel'))
            .selected,
        isTrue,
      );
    },
  );

  testWidgets('choosing a project updates the detail in place', (tester) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return Row(
                children: [
                  SizedBox(
                    width: 280,
                    child: ProjectList(
                      folders: const ['/jobs/castle', '/jobs/wheel'],
                      selected: selected,
                      subtitleFor: (_) => 'Not started',
                      onSelect: (folder) => setState(() => selected = folder),
                      onNew: () {},
                      onOpen: () {},
                    ),
                  ),
                  Expanded(
                    child: selected == null
                        ? const Text('Select a project')
                        : Text(selected!),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('Select a project'), findsOneWidget);
    await tester.tap(find.text('castle'));
    await tester.pump();
    expect(find.text('/jobs/castle'), findsOneWidget);
    expect(find.text('Select a project'), findsNothing);

    await tester.tap(find.text('wheel'));
    await tester.pump();
    expect(find.text('/jobs/wheel'), findsOneWidget);
    expect(find.text('/jobs/castle'), findsNothing);
  });
}
