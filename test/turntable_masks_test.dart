import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/video_dialog.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';

void main() {
  testWidgets(
    'the turntable dialog uses the measured period and offers debug',
    (tester) async {
      final analysis = parseTurnAnalysis(
        jsonEncode({
          'period_seconds': 7.77,
          'tilt_degrees': 46.2,
          'roll_degrees': -0.05,
          'turn_degrees': 443.1,
          'frame_angles_degrees': List.generate(250, (frame) => frame * 1.5),
          'selections': {
            '3': List.generate(120, (frame) => frame * 2),
            '4': List.generate(90, (frame) => frame * 2),
            '5': <int>[],
            '10': List.generate(36, (frame) => 10 + frame * 6),
          },
        }),
      )!;
      int? choice;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () async {
                  choice = await showTurntableDegreeDialog(
                    context,
                    analysis: analysis,
                  );
                },
                child: const Text('open'),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('One revolution in 7.77 s'), findsOneWidget);
      expect(
        find.text('Camera tilt 46.2° from the rotation axis'),
        findsOneWidget,
      );
      expect(find.text('Every 3° · 120 photos'), findsOneWidget);
      expect(find.text('Every 4° · 90 photos'), findsOneWidget);
      final unavailable = find.widgetWithText(
        TextButton,
        'Every 5° · 72 photos',
      );
      expect(tester.widget<TextButton>(unavailable).onPressed, isNull);
      await tester.tap(find.text('Every 10° · 36 photos (debug)'));
      await tester.pumpAndSettle();
      expect(choice, 10);
      expect(
        analysis.selections[choice],
        List.generate(36, (frame) => 10 + frame * 6),
      );
    },
  );

  test('turntable neighbors follow the frame order, not the scene order', () {
    final scene = [
      'dense/images/frame_0002.png',
      'dense/images/frame_0001.png',
      'dense/images/frame_0003.png',
    ].join('\n');
    final lines = turntableNeighborLines(scene.codeUnits);
    expect(lines, ['1 2 0', '0 1 2', '2 0 1']);
  });

  test('a COLMAP mask keeps the photo name and adds .png', () {
    expect(colmapMaskName('frame_0001.jpg'), 'frame_0001.jpg.png');
    expect(colmapMaskName('frame_0001.png'), 'frame_0001.png.png');
  });

  test('mask progress lines are counted photos', () {
    expect(parseMaskProgress('progress 2 20')?.done, 2);
    expect(parseMaskProgress('progress 2 20')?.total, 20);
    expect(parseMaskProgress('loading the model'), isNull);
    expect(parseMaskProgress('progress 3 2'), isNull);
  });

  test('the weight file is the first place that has it', () {
    final found = findBriaModel(
      toolDirectory: '/tools',
      currentDirectory: '/repo',
      home: '/Users/me',
      exists: (candidate) =>
          candidate.endsWith('models/bria-rmbg/bria-rmbg.onnx'),
    );
    expect(found, '/repo/models/bria-rmbg/bria-rmbg.onnx');
  });

  test('rembg is the tools venv before PATH', () {
    final python = findRembgPython(
      windows: false,
      toolDirectory: '/tools',
      currentDirectory: '/repo',
      pathVariable: '/usr/bin',
      exists: (candidate) =>
          candidate == '/tools/rembg-venv/bin/python' ||
          candidate == '/usr/bin/python3',
      importsRembg: (candidate) => candidate.endsWith('rembg-venv/bin/python'),
    );
    expect(python.executable, '/tools/rembg-venv/bin/python');
  });

  test('every photo needs a non-empty mask', () async {
    final root = await Directory.systemTemp.createTemp('spg-masks-');
    addTearDown(() => root.delete(recursive: true));
    final images = Directory(path.join(root.path, 'images'))..createSync();
    final masks = Directory(path.join(root.path, 'masks'))..createSync();
    File(path.join(images.path, 'frame_0001.jpg')).writeAsBytesSync([1]);
    expect(masksCoverPhotos(images.path, masks.path), isFalse);
    File(path.join(masks.path, 'frame_0001.jpg.png'))
        .writeAsBytesSync([1, 2, 3]);
    expect(masksCoverPhotos(images.path, masks.path), isTrue);
  });

  test('the mask script thresholds gray to black', () {
    final script = path.join(
      Directory.current.path,
      'python',
      'turntable_masks.py',
    );
    final result = Process.runSync('python3', [script, '--check-threshold']);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout.toString().trim(), 'ok');
  });
}
