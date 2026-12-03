import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/projects/new_project.dart';
import 'package:simple_photogrammetry_gui/projects/project_actions.dart';
import 'package:simple_photogrammetry_gui/projects/project_dialogs.dart';
import 'package:simple_photogrammetry_gui/projects/project_library.dart';
import 'package:simple_photogrammetry_gui/projects/project_list.dart';
import 'package:simple_photogrammetry_gui/projects/project_stages.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a typed project name drops illegal characters', () {
    expect(projectNameFromText('Castle'), 'Castle');
    expect(projectNameFromText('keep:me'), 'keepme');
    expect(projectNameFromText('   '), '');
    expect(projectNameFromText('CON'), 'CON_');
  });

  test('import copies photos into the project and leaves the source', () async {
    final root = await Directory.systemTemp.createTemp('spg-import');
    addTearDown(() => root.delete(recursive: true));
    final project = Directory(path.join(root.path, 'castle'))..createSync();
    final photos = Directory(path.join(root.path, 'photos'))..createSync();
    await File(path.join(photos.path, 'keep.jpg')).writeAsString('photo');
    await File(path.join(photos.path, 'note.txt')).writeAsString('skip');

    expect(await importImagesIntoProject(photos.path, project.path), 1);
    await writeProjectDescription(project.path, 'a wheel');

    final imported = File(
      path.join(project.path, importedImagesFolderName, 'keep.jpg'),
    );
    expect(imported.existsSync(), isTrue);
    expect(imported.readAsStringSync(), 'photo');
    expect(
      File(path.join(project.path, importedImagesFolderName, 'note.txt'))
          .existsSync(),
      isFalse,
    );
    expect(File(path.join(photos.path, 'keep.jpg')).existsSync(), isTrue);
    expect(readProjectDescription(project.path), 'a wheel');
    expect(
      await importImagesIntoProject(
        Directory(path.join(root.path, 'empty')).path,
        project.path,
      ),
      0,
    );
    expect(imported.existsSync(), isTrue);
  });

  test('delete removes imported photos and keeps an outside folder', () async {
    final root = await Directory.systemTemp.createTemp('spg-import-delete');
    addTearDown(() => root.delete(recursive: true));
    final project = Directory(path.join(root.path, 'castle'))..createSync();
    final photos = Directory(path.join(root.path, 'photos'))..createSync();
    await File(path.join(photos.path, 'keep.jpg')).writeAsString('photo');
    await importImagesIntoProject(photos.path, project.path);

    await deleteProjectDirectory(
      project.path,
      photoFolder: importedImagesPath(project.path),
    );

    expect(Directory(project.path).existsSync(), isFalse);
    expect(File(path.join(photos.path, 'keep.jpg')).existsSync(), isTrue);
  });

  test('a not-started project remembers its photo folder', () async {
    final root = await Directory.systemTemp.createTemp('spg-source');
    addTearDown(() => root.delete(recursive: true));
    final project = Directory(path.join(root.path, 'castle'))..createSync();
    final photos = Directory(path.join(root.path, 'photos'))..createSync();
    await File(path.join(photos.path, 'a.jpg')).writeAsString('a');

    await writeSourceFolder(project.path, photos.path);

    expect(readSourceFolder(project.path), photos.path);
    expect(File(path.join(project.path, jobFileName)).existsSync(), isFalse);
    expect(resumableJobAt(project.path), isNull);
    expect(projectSubtitle(project.path), 'Not started');
  });

  test('rename moves the project and refuses a taken name', () async {
    final root = await Directory.systemTemp.createTemp('spg-rename');
    addTearDown(() => root.delete(recursive: true));
    final project = Directory(path.join(root.path, 'castle'))..createSync();
    final photos = Directory(path.join(root.path, 'photos'))..createSync();
    await File(path.join(photos.path, 'a.jpg')).writeAsString('a');
    await writeSourceFolder(project.path, photos.path);
    Directory(path.join(root.path, 'wheel')).createSync();

    expect(
      () => renamedProjectPath(
        projectPath: project.path,
        requestedName: 'wheel',
        exists: (candidate) => Directory(candidate).existsSync(),
      ),
      throwsA(isA<ProjectNameTaken>()),
    );
    expect(Directory(project.path).existsSync(), isTrue);

    final destination = renamedProjectPath(
      projectPath: project.path,
      requestedName: 'keep:me',
      exists: (candidate) => Directory(candidate).existsSync(),
    );
    await Directory(project.path).rename(destination);

    expect(path.basename(destination), 'keepme');
    expect(Directory(destination).existsSync(), isTrue);
    expect(Directory(project.path).existsSync(), isFalse);
    expect(readSourceFolder(destination), photos.path);
    expect(Directory(photos.path).existsSync(), isTrue);
  });

  test('remove drops the row and leaves the folder', () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('spg-remove');
    addTearDown(() => root.delete(recursive: true));
    final project = Directory(path.join(root.path, 'castle'))..createSync();
    await rememberProjectFolder(project.path);
    await rememberProjectFolder(path.join(root.path, 'wheel'));

    final left = await forgetProjectFolder(project.path);

    expect(left, [path.join(root.path, 'wheel')]);
    expect(Directory(project.path).existsSync(), isTrue);
  });

  test('delete removes the project folder and keeps the photos', () async {
    final root = await Directory.systemTemp.createTemp('spg-delete');
    addTearDown(() => root.delete(recursive: true));
    final project = Directory(path.join(root.path, 'castle'))..createSync();
    final photos = Directory(path.join(root.path, 'photos'))..createSync();
    await File(path.join(project.path, sourceFileName)).writeAsString('{}');
    await File(path.join(photos.path, 'a.jpg')).writeAsString('a');

    await deleteProjectDirectory(project.path, photoFolder: photos.path);

    expect(Directory(project.path).existsSync(), isFalse);
    expect(File(path.join(photos.path, 'a.jpg')).existsSync(), isTrue);
  });

  test('delete refuses when the project folder is the photo folder', () async {
    final root = await Directory.systemTemp.createTemp('spg-keep-photos');
    addTearDown(() => root.delete(recursive: true));
    final project = Directory(path.join(root.path, 'castle'))..createSync();
    await File(path.join(project.path, 'a.jpg')).writeAsString('a');

    expect(
      () => deleteProjectDirectory(project.path, photoFolder: project.path),
      throwsA(isA<ProjectDeleteRefused>()),
    );
    expect(File(path.join(project.path, 'a.jpg')).existsSync(), isTrue);
  });

  test('a missing folder says so', () {
    final missing = path.join(Directory.systemTemp.path, 'spg-missing-row');
    expect(projectSubtitle(missing), 'Folder missing');
  });

  test('replace keeps the row in place', () async {
    SharedPreferences.setMockInitialValues({});
    await rememberProjectFolder('/jobs/castle');
    await rememberProjectFolder('/jobs/wheel');
    expect(await replaceProjectFolder('/jobs/castle', '/jobs/keep'), [
      '/jobs/wheel',
      '/jobs/keep',
    ]);
  });

  testWidgets('delete asks before it confirms', (tester) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDeleteProjectDialog(context, '/jobs/castle');
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The photo folder is kept.'), findsOneWidget);
    expect(find.text('Name'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isFalse);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('new project asks for a name and a description', (tester) async {
    NewProjectRequest? request;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                request = await showNewProjectDialog(context);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(request, isNull);

    await tester.enterText(find.byType(TextField).at(0), 'Castle');
    await tester.enterText(find.byType(TextField).at(1), 'a wheel');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(request?.name, 'Castle');
    expect(request?.description, 'a wheel');
  });

  testWidgets('the list shows the actions it was given', (tester) async {
    var removed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectList(
            folders: const ['/jobs/castle'],
            selected: '/jobs/castle',
            subtitleFor: (_) => 'Folder missing',
            onSelect: (_) {},
            onNew: () {},
            onOpen: () {},
            onRemove: () => removed = true,
          ),
        ),
      ),
    );
    expect(find.text('Rename'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Select Video'), findsNothing);
    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(removed, isTrue);
  });

  testWidgets('Select Video is the control under Open folder', (tester) async {
    var videos = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProjectList(
            folders: const [],
            selected: null,
            subtitleFor: (_) => '',
            onSelect: (_) {},
            onNew: () {},
            onOpen: () {},
            onVideo: () => videos++,
          ),
        ),
      ),
    );
    expect(find.text('Select Video'), findsOneWidget);
    await tester.tap(find.text('Select Video'));
    await tester.pump();
    expect(videos, 1);
  });
}
