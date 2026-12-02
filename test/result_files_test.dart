import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/scanningScreen/result_actions.dart';
import 'package:simple_photogrammetry_gui/utils/result_files.dart';

void main() {
  test('a finished job is Done, with or without the elapsed time', () {
    expect(jobIsDone('Done'), isTrue);
    expect(jobIsDone('Done · 18 min'), isTrue);
    expect(jobIsDone('10/10 Texturing Mesh'), isFalse);
    expect(
      jobIsDone('Failed at texturing: texrecon exited with code 1'),
      isFalse,
    );
  });

  test('the result is the textured mesh or the splat', () {
    expect(
      jobResultPath(outputFolder: '/out', splat: false, splatSteps: '30000'),
      '/out/textured.obj',
    );
    expect(
      jobResultPath(outputFolder: '/out', splat: true, splatSteps: '30000'),
      '/out/export_30000.ply',
    );
    expect(
      jobResultPath(outputFolder: '', splat: false, splatSteps: '30000'),
      isNull,
    );
  });

  test('the zip holds the obj, the mtl and every texture it names', () {
    final root = Directory.systemTemp.createTempSync('spg-zip-');
    addTearDown(() => root.deleteSync(recursive: true));
    final obj = File(path.join(root.path, 'textured.obj'));
    obj.writeAsStringSync('mtllib textured.mtl\nv 0 0 0\n');
    File(path.join(root.path, 'textured.mtl')).writeAsStringSync('''
newmtl material0000
map_Kd textured_material0000_map_Kd.png
map_Kd -s 1 1 1 tile.png
# map_Kd ignored.png
''');
    File(
      path.join(root.path, 'textured_material0000_map_Kd.png'),
    ).writeAsBytesSync([1, 2, 3]);
    File(path.join(root.path, 'tile.png')).writeAsBytesSync([4]);
    File(path.join(root.path, 'ignored.png')).writeAsBytesSync([5]);
    File(path.join(root.path, 'notes.txt')).writeAsStringSync('not a texture');

    final zipPath = writeTexturedMeshZip(obj.path);
    expect(path.basename(zipPath), 'textured_mesh.zip');

    final archive = ZipDecoder().decodeBytes(File(zipPath).readAsBytesSync());
    expect(archive.files.map((file) => file.name), [
      'textured.obj',
      'textured.mtl',
      'textured_material0000_map_Kd.png',
      'tile.png',
    ]);
  });

  test('a missing texture is reported and no zip is left behind', () {
    final root = Directory.systemTemp.createTempSync('spg-zip-missing-');
    addTearDown(() => root.deleteSync(recursive: true));
    final obj = File(path.join(root.path, 'textured.obj'));
    obj.writeAsStringSync('mtllib textured.mtl\n');
    File(
      path.join(root.path, 'textured.mtl'),
    ).writeAsStringSync('map_Kd gone.png\n');

    expect(
      () => writeTexturedMeshZip(obj.path),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      File(path.join(root.path, 'textured_mesh.zip')).existsSync(),
      isFalse,
    );
    expect(
      File(path.join(root.path, 'textured_mesh.zip.partial')).existsSync(),
      isFalse,
    );
  });

  test('reveal and open use the platform file manager and the default app', () {
    const file = '/jobs/out/textured.obj';

    expect(revealAction(file, operatingSystem: 'macos').executable, 'open');
    expect(revealAction(file, operatingSystem: 'macos').arguments.first, '-R');
    expect(
      revealAction(file, operatingSystem: 'macos').arguments.last,
      endsWith('textured.obj'),
    );
    expect(revealButtonLabel('macos'), 'Show in Finder');
    expect(openAction(file, operatingSystem: 'macos').arguments, [
      endsWith('textured.obj'),
    ]);

    expect(
      revealAction(file, operatingSystem: 'windows').executable,
      'explorer',
    );
    expect(
      revealAction(file, operatingSystem: 'windows').arguments.single,
      contains('/select,'),
    );
    expect(revealButtonLabel('windows'), 'Show in Explorer');
    expect(openAction(file, operatingSystem: 'windows').executable, 'cmd');

    expect(
      revealAction(file, operatingSystem: 'linux').executable,
      'dbus-send',
    );
    expect(
      revealFallback(file, operatingSystem: 'linux')!.executable,
      'xdg-open',
    );
    expect(revealButtonLabel('linux'), 'Show in File Manager');
    expect(openAction(file, operatingSystem: 'linux').executable, 'xdg-open');
    expect(revealFallback(file, operatingSystem: 'macos'), isNull);
  });

  testWidgets('a finished mesh offers reveal, open and a zip', (tester) async {
    final launched = <ResultAction>[];
    String? zipped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JobResultBar(
            outputFolder: '/out',
            splat: false,
            splatSteps: '30000',
            operatingSystem: 'macos',
            fileExists: (_) => true,
            run: (action) async => launched.add(action),
            saveZip: (objPath) async => zipped = objPath,
          ),
        ),
      ),
    );

    expect(find.text('Show in Finder'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Save as ZIP'), findsOneWidget);
    expect(find.text('View'), findsNothing);

    await tester.tap(find.text('Show in Finder'));
    await tester.pump();
    expect(launched.single.executable, 'open');
    expect(launched.single.arguments.first, '-R');

    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(launched.last.arguments, [endsWith('textured.obj')]);

    await tester.tap(find.text('Save as ZIP'));
    await tester.pump();
    expect(zipped, endsWith('textured.obj'));
  });

  testWidgets('a finished splat has no zip', (tester) async {
    String? viewed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JobResultBar(
            outputFolder: '/out',
            splat: true,
            splatSteps: '5000',
            operatingSystem: 'windows',
            fileExists: (_) => true,
            run: (_) async {},
            viewSplat: (plyPath) async => viewed = plyPath,
          ),
        ),
      ),
    );

    expect(find.text('Show in Explorer'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('View'), findsOneWidget);
    expect(find.text('Save as ZIP'), findsNothing);

    await tester.tap(find.text('View'));
    await tester.pump();
    expect(viewed, endsWith('export_5000.ply'));
  });

  testWidgets('nothing is offered when the result file is absent', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: JobResultBar(
            outputFolder: '/out',
            splat: false,
            splatSteps: '30000',
            operatingSystem: 'macos',
            fileExists: _absent,
          ),
        ),
      ),
    );

    expect(find.text('Open'), findsNothing);
  });
}

bool _absent(String path) => false;
