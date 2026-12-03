import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/video_dialog.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';
import 'package:simple_photogrammetry_gui/utils/video_frames.dart';

void main() {
  test('mp4 and mov are videos, including iPhone capitals', () {
    expect(isVideoName('IMG_0001.MOV'), isTrue);
    expect(isVideoName('clip.mp4'), isTrue);
    expect(isVideoName('clip.MP4'), isTrue);
    expect(isVideoName('clip.mov'), isTrue);
    expect(isVideoName('clip.avi'), isFalse);
    expect(isVideoName('clip.mp4.txt'), isFalse);
  });

  test('frames per second and a target count', () {
    expect(
      extractionFps(
        perSecond: true,
        framesPerSecond: 2,
        targetCount: 40,
        durationSeconds: null,
      ),
      2,
    );
    expect(
      extractionFps(
        perSecond: true,
        framesPerSecond: 0,
        targetCount: 40,
        durationSeconds: 10,
      ),
      isNull,
    );
    expect(
      extractionFps(
        perSecond: false,
        framesPerSecond: 2,
        targetCount: 40,
        durationSeconds: 10,
      ),
      4,
    );
    expect(
      extractionFps(
        perSecond: false,
        framesPerSecond: 2,
        targetCount: 40,
        durationSeconds: null,
      ),
      isNull,
    );
    expect(
      extractionFps(
        perSecond: false,
        framesPerSecond: 2,
        targetCount: 0,
        durationSeconds: 10,
      ),
      isNull,
    );
  });

  test('ffmpeg duration and progress use the clock', () {
    expect(
      parseFfmpegDuration(
        'Duration: 00:01:30.50, start: 0.000000, bitrate: 100 kb/s',
      ),
      90.5,
    );
    expect(parseFfmpegDuration('no duration here'), isNull);

    final progress = FfmpegProgress();
    progress.addLine('out_time_ms=2000000');
    expect(progress.seconds, 2);
    progress.addLine('out_time=00:00:01.500000');
    progress.addLine('out_time_ms=9000000');
    expect(progress.seconds, 1.5);
    progress.addLine('frame=12');
    progress.addLine('progress=continue');
    expect(progress.frames, 12);
    expect(progress.ended, isFalse);
    progress.addLine('progress=end');
    expect(progress.ended, isTrue);

    expect(
      extractionFraction(outSeconds: 2, durationSeconds: 8, ended: false),
      0.25,
    );
    expect(
      extractionFraction(outSeconds: 2, durationSeconds: 8, ended: true),
      1,
    );
    expect(
      extractionFraction(outSeconds: null, durationSeconds: null, ended: false),
      isNull,
    );
    expect(extractionStatus(fraction: 0.4), 'Extracting frames… 40%');
    expect(extractionStatus(frames: 12), 'Extracting frames… 12');
    expect(extractionStatus(), 'Extracting frames…');
  });

  test('extraction keeps portrait rotation and names the frames', () {
    final arguments = ffmpegExtractArguments(
      videoPath: '/clips/phone.MOV',
      framesPerSecond: 2,
      outputPattern: '/project/images/frame_%04d.jpg',
    );
    expect(arguments, [
      '-hide_banner',
      '-nostdin',
      '-nostats',
      '-i',
      '/clips/phone.MOV',
      '-vf',
      'fps=2',
      '-q:v',
      '2',
      '-progress',
      'pipe:1',
      '/project/images/frame_%04d.jpg',
    ]);
    expect(arguments, isNot(contains('-noautorotate')));
    expect(formatFps(40 / 10), '4');
    expect(formatFps(1.5), '1.5');
  });

  test('Homebrew ffmpeg is found when PATH omits it', () {
    const homebrew = '/opt/homebrew/bin/ffmpeg';
    final search = findFfmpeg(
      macOS: true,
      windows: false,
      toolDirectory: '/Applications/missing-tools',
      pathVariable: '/usr/bin:/bin',
      exists: (candidate) => candidate == homebrew,
    );
    expect(search.executable, homebrew);
    expect(search.looked, ['/Applications/missing-tools/ffmpeg', homebrew]);
  });

  test('PATH is used after the Mac directories miss', () {
    final search = findFfmpeg(
      macOS: true,
      windows: false,
      toolDirectory: '/tools',
      pathVariable: '/usr/bin:/bin',
      exists: (candidate) => candidate == '/usr/bin/ffmpeg',
    );
    expect(search.executable, '/usr/bin/ffmpeg');
    expect(search.looked, contains('/opt/homebrew/bin/ffmpeg'));
    expect(search.looked, contains('/usr/local/bin/ffmpeg'));
  });

  test('Windows looks for ffmpeg.exe on its PATH', () {
    final expected = path.join(r'C:\tools', 'ffmpeg.exe');
    final search = findFfmpeg(
      macOS: false,
      windows: true,
      pathVariable: r'C:\empty;C:\tools',
      exists: (candidate) => candidate == expected,
    );
    expect(search.executable, expected);
    expect(
      search.looked.any((place) => place.contains('/opt/homebrew')),
      isFalse,
    );
  });

  test('a missing ffmpeg names the places that were searched', () {
    expect(
      missingFfmpegMessage(macOS: true, toolDirectory: '/tools'),
      'FFmpeg was not found.\n'
      'Looked in:\n'
      '/tools\n'
      '/opt/homebrew/bin\n'
      '/usr/local/bin\n'
      'PATH',
    );
    expect(
      missingFfmpegMessage(macOS: false, toolDirectory: null),
      contains('the tools folder'),
    );
    expect(
      missingFfmpegMessage(macOS: false, toolDirectory: null),
      isNot(contains('/opt/homebrew/bin')),
    );
  });

  testWidgets('the video dialog explains the camera has to move', (
    tester,
  ) async {
    VideoFrameRequest? request;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                request = await showVideoDialog(context);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Select Video'), findsOneWidget);
    expect(find.text(cameraMovementHint), findsOneWidget);
    expect(find.text('Project name'), findsOneWidget);
    expect(find.text('Frames per second'), findsWidgets);
    expect(find.text('Target count'), findsOneWidget);
    expect(find.text('Turntable'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(request, isNull);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a project name.'), findsOneWidget);
    expect(request, isNull);

    await tester.enterText(find.byType(TextField).at(0), 'rims1');
    await tester.enterText(find.byType(TextField).at(1), '0');
    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a number greater than zero.'), findsOneWidget);
    expect(request, isNull);

    await tester.enterText(find.byType(TextField).at(1), '2');
    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    expect(request?.name, 'rims1');
    expect(request?.perSecond, isTrue);
    expect(request?.framesPerSecond, 2);
    expect(request?.turntable, isFalse);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'rims1');
    await tester.tap(find.text('Target count'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '40');
    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    expect(request?.name, 'rims1');
    expect(request?.perSecond, isFalse);
    expect(request?.targetCount, 40);
    expect(request?.turntable, isFalse);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turntable'));
    await tester.pumpAndSettle();
    expect(find.text(turntableHint), findsOneWidget);
    expect(find.text(cameraMovementHint), findsNothing);
    await tester.enterText(find.byType(TextField).at(0), 'wheel');
    await tester.tap(find.text('Choose video'));
    await tester.pumpAndSettle();
    expect(request?.name, 'wheel');
    expect(request?.turntable, isTrue);
  });

  test('mp4 and mov frames can be extracted', () async {
    final ffmpeg = findFfmpeg(
      macOS: Platform.isMacOS,
      windows: Platform.isWindows,
      pathVariable: Platform.environment['PATH'],
    ).executable;
    if (ffmpeg == null) {
      markTestSkipped('ffmpeg is not installed');
      return;
    }
    final root = await Directory.systemTemp.createTemp('spg-video-');
    try {
      final mp4 = path.join(root.path, 'clip.mp4');
      final mov = path.join(root.path, 'clip.mov');
      await _ffmpeg(ffmpeg, [
        '-y',
        '-f',
        'lavfi',
        '-i',
        'testsrc=size=160x120:rate=30',
        '-t',
        '1',
        '-pix_fmt',
        'yuv420p',
        mp4,
      ]);
      await _ffmpeg(ffmpeg, ['-y', '-i', mp4, '-c', 'copy', mov]);

      final mp4Frames = path.join(root.path, 'mp4');
      final mp4Result = await extractFrames(
        ffmpeg: ffmpeg,
        videoPath: mp4,
        imagesDirectory: mp4Frames,
        framesPerSecond: 2,
        durationSeconds: 1,
      );
      expect(mp4Result.stopped, isFalse);
      expect(mp4Result.error, isNull);
      _expectJpegs(mp4Frames, mp4Result.frames);

      final movFrames = path.join(root.path, 'mov');
      final movResult = await extractFrames(
        ffmpeg: ffmpeg,
        videoPath: mov,
        imagesDirectory: movFrames,
        framesPerSecond: 2,
        durationSeconds: await probeVideoDuration(ffmpeg, mov),
      );
      expect(movResult.stopped, isFalse);
      expect(movResult.error, isNull);
      _expectJpegs(movFrames, movResult.frames);

      final stopped = path.join(root.path, 'stopped');
      Process? running;
      final stoppedResult = await extractFrames(
        ffmpeg: ffmpeg,
        videoPath: mp4,
        imagesDirectory: stopped,
        framesPerSecond: 2,
        durationSeconds: 1,
        shouldStop: () => running != null,
        register: (process) => running = process,
      );
      expect(stoppedResult.stopped, isTrue);
      expect(stoppedResult.error, isNull);
      expect(running, isNotNull);
    } finally {
      await root.delete(recursive: true);
    }
  });
}

Future<void> _ffmpeg(String ffmpeg, List<String> arguments) async {
  final process = await Process.start(ffmpeg, arguments);
  final stderr = process.stderr.transform(utf8.decoder).join();
  final stdout = process.stdout.drain<void>();
  final code = await process.exitCode;
  await stdout;
  final err = await stderr;
  if (code != 0) {
    throw Exception('ffmpeg failed ($code): $err');
  }
}

void _expectJpegs(String directory, int reported) {
  final files = Directory(directory)
      .listSync()
      .whereType<File>()
      .where((file) => file.path.toLowerCase().endsWith('.jpg'))
      .toList();
  expect(reported, files.length);
  expect(files, isNotEmpty);
  expect(files.length, lessThan(5));
  for (final file in files) {
    expect(path.basename(file.path), startsWith('frame_'));
    final bytes = file.readAsBytesSync();
    expect(bytes.length, greaterThan(100));
    expect(bytes[0], 0xff);
    expect(bytes[1], 0xd8);
  }
}
