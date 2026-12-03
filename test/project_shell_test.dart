import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/projects/new_project.dart';
import 'package:simple_photogrammetry_gui/projects/project_library.dart';
import 'package:simple_photogrammetry_gui/projects/project_list.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

JobRecord _record({
  required String images,
  bool splat = false,
  String? completed,
  String? failed,
  String splatSteps = '30000',
}) {
  return JobRecord(
    images: images,
    splat: splat,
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

  test('the tab set stays fixed for the mode', () {
    expect(stagesFor(splat: false).map(stageLabel), [
      'Sources',
      'Cameras',
      'Dense',
      'Mesh',
      'Texture',
      'Scene',
    ]);
    expect(stagesFor(splat: true).map(stageLabel), [
      'Sources',
      'Cameras',
      'Splat',
      'Scene',
    ]);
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
          stage: ProjectStage.scene,
          outputPath: root.path,
          record: record,
        ).message,
        'The scene preview will show the finished model here.',
      );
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
