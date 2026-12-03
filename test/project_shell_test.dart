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
import 'package:simple_photogrammetry_gui/projects/project_stage_view.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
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
      'Mask',
      'Cameras',
      'Dense',
      'Mesh',
      'Texture',
      'Status',
    ]);
    expect(
      followedStageIndex(splat: false, record: null, nextStep: null),
      stagesFor(splat: false).indexOf(ProjectStage.settings),
    );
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

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProjectStageView(
              stage: ProjectStage.cameras,
              outputPath: root.path,
              record: _record(
                images: images.path,
                completed: jobAlign,
                turntable: true,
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
