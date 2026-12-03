import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/scanningScreen/job_resume_dialog.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

JobRecord _record({
  String? completed,
  String? failed,
  String meshing = 'poissonrecon',
}) {
  return JobRecord(
    images: '/photos/castle',
    splat: false,
    quality: 2,
    matching: 'exhaustive',
    overlap: '10',
    meshing: meshing,
    splatSteps: '30000',
    completed: completed,
    failed: failed,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('copied photos', () {
    test('one of two photos is incomplete', () {
      expect(copiedPhotosComplete(['a.jpg', 'b.jpg'], {'a.jpg': 4}), isFalse);
    });

    test('a zero-byte copy is incomplete', () {
      expect(copiedPhotosComplete(['a.jpg'], {'a.jpg': 0}), isFalse);
    });

    test('two non-empty copies are complete', () {
      expect(
        copiedPhotosComplete(
          ['a.jpg', 'b.jpg'],
          {'a.jpg': 1, 'b.jpg': 2, 'extra.jpg': 9},
        ),
        isTrue,
      );
    });

    test('two copies out of ten are incomplete', () {
      final names = [for (var i = 0; i < 10; i++) 'p$i.jpg'];
      expect(
        copiedPhotosComplete(names, {'p0.jpg': 10, 'p1.jpg': 10}),
        isFalse,
      );
    });

    test('a photo name with a space matches its renamed copy', () {
      expect(
        copiedPhotosComplete(['my photo.jpg'], {'my_photo.jpg': 3}),
        isTrue,
      );
    });

    test('a resized photo counts when its type changes to png', () {
      expect(
        copiedPhotosComplete(['frame_001.jpg'], {'frame_001.png': 40}),
        isTrue,
      );
      expect(
        copiedPhotosComplete(['my photo.jpg'], {'my_photo.png': 3}),
        isTrue,
      );
    });

    test('a folder with no photos is incomplete', () {
      expect(copiedPhotosComplete(['notes.txt'], {}), isFalse);
    });
  });

  group('job file', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('spg-job-');
    });

    tearDown(() async {
      await root.delete(recursive: true);
    });

    test('round-trips the settings and the last step', () {
      final record = _record(completed: jobOpenmvs, failed: jobDense);
      final restored = JobRecord.fromJson(record.toJson());
      expect(restored, isNotNull);
      expect(restored!.images, record.images);
      expect(restored.splat, record.splat);
      expect(restored.quality, record.quality);
      expect(restored.matching, record.matching);
      expect(restored.overlap, record.overlap);
      expect(restored.meshing, record.meshing);
      expect(restored.splatSteps, record.splatSteps);
      expect(restored.singleCamera, isFalse);
      expect(restored.completed, jobOpenmvs);
      expect(restored.failed, jobDense);
    });

    test('a job saved before shared cameras stays off', () {
      final json = _record().toJson();
      json.remove('singleCamera');
      expect(JobRecord.fromJson(json)!.singleCamera, isFalse);

      final video = JobRecord(
        images: '/photos/castle',
        splat: false,
        quality: 1,
        matching: 'sequential_matcher',
        overlap: '30',
        meshing: 'poissonrecon',
        splatSteps: '30000',
        singleCamera: true,
      );
      final restored = JobRecord.fromJson(video.toJson())!;
      expect(restored.singleCamera, isTrue);
      expect(restored.turntable, isFalse);
      expect(restored.matching, 'sequential_matcher');
      expect(video.copyWith(completed: jobPrepare).singleCamera, isTrue);
    });

    test('a turntable job keeps its mask flag', () {
      final video = JobRecord(
        images: '/photos/wheel',
        splat: false,
        quality: 1,
        matching: 'sequential_matcher',
        overlap: '30',
        meshing: 'poissonrecon',
        splatSteps: '30000',
        singleCamera: true,
        turntable: true,
      );
      final restored = JobRecord.fromJson(video.toJson())!;
      expect(restored.turntable, isTrue);
      expect(restored.copyWith(completed: jobPrepare).turntable, isTrue);
      final older = video.toJson()..remove('turntable');
      expect(JobRecord.fromJson(older)!.turntable, isFalse);
    });

    test('rejects a file that is not a job', () {
      final file = File(path.join(root.path, jobFileName));
      file.writeAsStringSync('not json');
      expect(readJobFile(file), isNull);
      file.writeAsStringSync('{"images": 1}');
      expect(readJobFile(file), isNull);
      expect(readJobFile(File(path.join(root.path, 'missing.json'))), isNull);
    });

    test('a leftover partial file does not replace the job', () {
      final file = File(path.join(root.path, jobFileName));
      final record = _record(completed: jobPrepare);
      writeJobFileSync(file, record);
      expect(File('${file.path}.partial').existsSync(), isFalse);

      File('${file.path}.partial').writeAsStringSync('{"images":"nope"}');
      expect(readJobFile(file)!.completed, jobPrepare);

      writeJobFileSync(file, record.copyWith(completed: jobExtract));
      expect(File('${file.path}.partial').existsSync(), isFalse);
      expect(readJobFile(file)!.completed, jobExtract);
      expect(readJobFile(file)!.images, '/photos/castle');
    });

    test('start over removes the working files and keeps the result', () async {
      final temp = Directory(path.join(root.path, 'temp', 'sparse'));
      await temp.create(recursive: true);
      await File(path.join(temp.path, 'images.bin')).writeAsString('x');
      await File(path.join(root.path, jobFileName)).writeAsString('{}');
      await File(path.join(root.path, '$jobFileName.partial'))
          .writeAsString('{}');
      await File(path.join(root.path, 'textured.obj')).writeAsString('mesh');

      await clearJobTemporaryFiles(root.path);

      expect(Directory(path.join(root.path, 'temp')).existsSync(), isFalse);
      expect(File(path.join(root.path, jobFileName)).existsSync(), isFalse);
      expect(
        File(path.join(root.path, '$jobFileName.partial')).existsSync(),
        isFalse,
      );
      expect(File(path.join(root.path, 'textured.obj')).existsSync(), isTrue);
    });

    test('rebuilding after masks keeps the photos and the masks', () async {
      final scaled = Directory(path.join(root.path, 'temp', 'images_scaled'));
      final masks = Directory(path.join(root.path, 'temp', 'image_masks'));
      await scaled.create(recursive: true);
      await masks.create(recursive: true);
      await File(path.join(scaled.path, 'frame_0001.png')).writeAsBytes([1]);
      await File(path.join(scaled.path, 'project.nvm')).writeAsString('old');
      await File(path.join(masks.path, 'frame_0001.png.png')).writeAsBytes([1]);
      await File(path.join(root.path, 'temp', 'database.db')).writeAsBytes([1]);
      await File(path.join(root.path, 'textured.obj')).writeAsString('mesh');
      await File(path.join(root.path, 'textured_material0000_map_Kd.png'))
          .writeAsBytes([1]);
      writeJobFileSync(
        File(path.join(root.path, jobFileName)),
        JobRecord(
          images: '/photos/wheel',
          splat: false,
          quality: 1,
          matching: 'sequential_matcher',
          overlap: '30',
          meshing: 'poissonrecon',
          splatSteps: '30000',
          singleCamera: true,
          turntable: true,
          completed: jobTexture,
          failed: jobMesh,
        ),
      );

      await rewindAfterMasks(root.path);

      expect(
        File(path.join(scaled.path, 'frame_0001.png')).existsSync(),
        isTrue,
      );
      expect(
        File(path.join(masks.path, 'frame_0001.png.png')).existsSync(),
        isTrue,
      );
      expect(File(path.join(scaled.path, 'project.nvm')).existsSync(), isFalse);
      expect(
        File(path.join(root.path, 'temp', 'database.db')).existsSync(),
        isFalse,
      );
      expect(File(path.join(root.path, 'textured.obj')).existsSync(), isFalse);
      expect(
        File(path.join(root.path, 'textured_material0000_map_Kd.png'))
            .existsSync(),
        isFalse,
      );
      final saved = readJobFile(File(path.join(root.path, jobFileName)));
      expect(saved?.completed, jobPrepare);
      expect(saved?.failed, isNull);
      expect(saved?.turntable, isTrue);
    });
  });

  group('where to resume', () {
    test('an unfinished step inside the completed prefix is redone', () {
      expect(
        firstStepToRun(
          _record(completed: jobExtract),
          outputsComplete: (step) => step != jobPrepare,
        ),
        jobPrepare,
      );
    });

    test('a job whose every result is present is finished', () {
      expect(
        firstStepToRun(
          _record(completed: jobTexture),
          outputsComplete: (_) => true,
        ),
        isNull,
      );
    });

    test('labels an interruption and a failure differently', () {
      final stopped = _record();
      expect(resumeActionLabel(stopped), 'Resume');
      expect(
        resumePrompt(stopped, jobDense),
        'It stopped during dense reconstruction. The photos are in castle.',
      );

      final failed = stopped.copyWith(failed: jobDense);
      expect(resumeActionLabel(failed), 'Retry from the failed step');
      expect(
        resumePrompt(failed, jobDense),
        'It failed during dense reconstruction. The photos are in castle.',
      );
    });
  });

  testWidgets('a failed job offers retry and start over', (tester) async {
    JobChoice? choice;
    final record = _record(failed: jobDense);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showJobResumeDialog(context, record, jobDense);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Retry this job?'), findsOneWidget);
    expect(find.text('Retry from the failed step'), findsOneWidget);
    expect(find.text('Start over'), findsOneWidget);
    expect(
      find.text(
        'It failed during dense reconstruction. The photos are in castle.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Start over'));
    await tester.pumpAndSettle();
    expect(choice, JobChoice.startOver);
  });

  testWidgets('an interrupted job offers resume', (tester) async {
    JobChoice? choice;
    final record = _record();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showJobResumeDialog(context, record, jobMatch);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Resume this job?'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    expect(
      find.text(
        'It stopped during feature matching. The photos are in castle.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(choice, JobChoice.resume);
  });
}
