import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/scanningScreen/photo_check_dialog.dart';
import 'package:simple_photogrammetry_gui/utils/photo_check.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('photo check', () {
    test('fewer than 20 photos warns, and 20 do not', () {
      final few = _folder([
        _coded('a.png', 1),
        _coded('b.png', 2),
        _coded('c.png', 3),
      ]);
      final many = _folder([
        for (var i = 0; i < 20; i++) _coded('photo-$i.png', i),
      ]);
      addTearDown(() {
        few.deleteSync(recursive: true);
        many.deleteSync(recursive: true);
      });

      final short = checkPhotos(few.path);
      expect(short.photoCount, 3);
      expect(short.tooFew, isTrue);
      expect(short.hasWarnings, isTrue);
      expect(
        fewPhotosSentence(3),
        '3 photos. About 20 or more usually reconstruct.',
      );
      expect(
        fewPhotosSentence(1),
        '1 photo. About 20 or more usually reconstruct.',
      );

      final full = checkPhotos(many.path);
      expect(full.photoCount, 20);
      expect(full.tooFew, isFalse);
      expect(full.scores, hasLength(20));
      expect(full.hasWarnings, isFalse);
    });

    test('a soft photo is listed and the sharp ones are not', () {
      final folder = _folder([
        for (var i = 0; i < 6; i++) _coded('sharp-$i.png', i),
        _flat(),
      ]);
      addTearDown(() => folder.deleteSync(recursive: true));

      final report = checkPhotos(folder.path);
      expect(report.blurry.map((photo) => photo.name), ['flat.png']);
      expect(report.leaveOut, contains('flat.png'));
      expect(report.scores, hasLength(7));
    });

    test('copies of one photo are near-duplicates, and one is kept', () {
      final copy = _coded('copy.png', 0);
      final folder = _folder([
        _Made('copy-a.png', copy.bytes),
        _Made('copy-b.png', copy.bytes),
        _coded('other.png', 8),
      ]);
      addTearDown(() => folder.deleteSync(recursive: true));

      final report = checkPhotos(folder.path);
      expect(report.duplicates, hasLength(1));
      expect(report.duplicates.single.names, ['copy-a.png', 'copy-b.png']);
      expect(report.duplicates.single.kept, 'copy-a.png');
      expect(report.leaveOut, ['copy-b.png']);
      expect(
        duplicateSentence(report.duplicates.single),
        'copy-a.png and copy-b.png look alike. copy-b.png is left out.',
      );
    });

    test('a turntable keeps frames that look alike', () {
      final copy = _coded('copy.png', 0);
      final folder = _folder([
        _Made('frame_0001.jpg', copy.bytes),
        _Made('frame_0002.jpg', copy.bytes),
        _coded('frame_0003.jpg', 8),
      ]);
      addTearDown(() => folder.deleteSync(recursive: true));

      final report = checkPhotos(folder.path, keepNearDuplicates: true);
      expect(report.duplicates, isEmpty);
      expect(report.leaveOut, isEmpty);
    });

    test('a different size and a different shape are flagged', () {
      final folder = _folder([
        _coded('a.png', 0),
        _coded('b.png', 1),
        _coded('c.png', 2),
        _coded('d.png', 3),
        _coded('square.png', 4, width: 64, height: 64),
        _coded('small.png', 5, width: 36, height: 32),
      ]);
      addTearDown(() => folder.deleteSync(recursive: true));

      final report = checkPhotos(folder.path);
      expect(report.differentSize.map((photo) => photo.name), [
        'small.png',
        'square.png',
      ]);
      expect(report.differentShape.map((photo) => photo.name), ['square.png']);
      expect(report.sizesShareMajority, isTrue);
      expect(report.commonWidth, 72);
      expect(report.commonHeight, 64);
      expect(report.leaveOut, ['small.png', 'square.png']);
      expect(
        sizeSentence(
          report.differentSize.first,
          commonWidth: 72,
          commonHeight: 64,
        ),
        'small.png is 36×32. Most photos are 72×64.',
      );
      expect(
        shapeSentence(report.differentShape.single),
        'square.png is a different shape.',
      );
    });

    test('a tie between sizes warns and leaves every photo in the job', () {
      final folder = _folder([
        _coded('a.png', 0, width: 72, height: 64),
        _coded('b.png', 1, width: 72, height: 64),
        _coded('c.png', 2, width: 36, height: 32),
        _coded('d.png', 3, width: 36, height: 32),
      ]);
      addTearDown(() => folder.deleteSync(recursive: true));

      final report = checkPhotos(folder.path);
      expect(report.sizesShareMajority, isFalse);
      expect(report.differentSize, hasLength(4));
      expect(report.leaveOut, isEmpty);
      expect(report.commonWidth, isNull);
    });

    test(
      'flagged photos move into the project, and an outside folder stays',
      () {
        final root = Directory.systemTemp.createTempSync('spg-project');
        final images = Directory(path.join(root.path, 'images'))..createSync();
        final outside = Directory.systemTemp.createTempSync('spg-outside');
        addTearDown(() {
          root.deleteSync(recursive: true);
          if (outside.existsSync()) outside.deleteSync(recursive: true);
        });
        File(path.join(images.path, 'keep.png'))
            .writeAsBytesSync(_flat().bytes);
        File(path.join(images.path, 'drop.png'))
            .writeAsBytesSync(_flat().bytes);
        File(path.join(outside.path, 'drop.png'))
            .writeAsBytesSync(_flat().bytes);

        expect(photosLiveInProject(root.path, images.path), isTrue);
        expect(
          leaveFlaggedPhotos(
            projectPath: root.path,
            imageFolder: images.path,
            names: const ['drop.png'],
          ),
          isTrue,
        );
        expect(File(path.join(images.path, 'keep.png')).existsSync(), isTrue);
        expect(File(path.join(images.path, 'drop.png')).existsSync(), isFalse);
        expect(
          File(path.join(root.path, 'left-out', 'drop.png')).existsSync(),
          isTrue,
        );

        expect(photosLiveInProject(root.path, outside.path), isFalse);
        expect(
          leaveFlaggedPhotos(
            projectPath: root.path,
            imageFolder: outside.path,
            names: const ['drop.png'],
          ),
          isFalse,
        );
        expect(File(path.join(outside.path, 'drop.png')).existsSync(), isTrue);
        expect(
          leaveFlaggedPhotos(
            projectPath: root.path,
            imageFolder: images.path,
            names: const ['../keep.png'],
          ),
          isFalse,
        );
        expect(File(path.join(images.path, 'keep.png')).existsSync(), isTrue);
      },
    );
  });

  testWidgets('continue anyway is always offered', (tester) async {
    final report = PhotoCheck(
      photoCount: 4,
      scores: const [],
      blurry: [PhotoScore(name: 'soft.png', width: 8, height: 8, sharpness: 1)],
      duplicates: const [],
      differentSize: const [],
      differentShape: const [],
      commonWidth: null,
      commonHeight: null,
      sizesShareMajority: true,
      shapesShareMajority: true,
      leaveOut: const ['soft.png'],
    );
    PhotoCheckChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showPhotoCheckDialog(
                  context,
                  report: report,
                  imageFolder: '/photos',
                  canLeaveOut: true,
                  thumbnail: (folder, name) =>
                      const SizedBox(width: 96, height: 72),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('These photos may reconstruct poorly'), findsOneWidget);
    expect(
      find.text('4 photos. About 20 or more usually reconstruct.'),
      findsOneWidget,
    );
    expect(find.text('Blurry'), findsOneWidget);
    expect(find.text('soft.png'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('Continue anyway'), findsOneWidget);
    expect(find.text('Leave out flagged photos'), findsOneWidget);

    await tester.tap(find.text('Continue anyway'));
    await tester.pumpAndSettle();
    expect(choice, PhotoCheckChoice.continueAnyway);
  });

  testWidgets('leave out is hidden when the photos are outside the project', (
    tester,
  ) async {
    final report = PhotoCheck(
      photoCount: 2,
      scores: const [],
      blurry: const [],
      duplicates: const [],
      differentSize: const [],
      differentShape: const [],
      commonWidth: null,
      commonHeight: null,
      sizesShareMajority: true,
      shapesShareMajority: true,
      leaveOut: const ['soft.png'],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPhotoCheckDialog(
                context,
                report: report,
                imageFolder: '/photos',
                canLeaveOut: false,
                thumbnail: (folder, name) => const SizedBox.shrink(),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Continue anyway'), findsOneWidget);
    expect(find.text('Leave out flagged photos'), findsNothing);
    expect(
      find.text('2 photos. About 20 or more usually reconstruct.'),
      findsOneWidget,
    );
  });

  test('the rims set warns about the soft frames', () {
    const folder =
        '/Users/sorlandet/Documents/Simple Photogrammetry/rims/images';
    if (!Directory(folder).existsSync()) return;
    final report = checkPhotos(folder);
    expect(report.photoCount, 58);
    expect(report.tooFew, isFalse);
    expect(report.differentSize, isEmpty);
    expect(report.differentShape, isEmpty);
    expect(report.duplicates, isEmpty);
    expect(report.blurry.map((photo) => photo.name), [
      'frame_003.jpg',
      'frame_023.jpg',
      'frame_002.jpg',
      'frame_036.jpg',
    ]);
    expect(report.hasWarnings, isTrue);
  });
}

Directory _folder(List<_Made> photos) {
  final directory = Directory.systemTemp.createTempSync('spg-check');
  for (final photo in photos) {
    File(path.join(directory.path, photo.name)).writeAsBytesSync(photo.bytes);
  }
  return directory;
}

class _Made {
  _Made(this.name, this.bytes);
  final String name;
  final List<int> bytes;
}

_Made _encode(String name, img.Image image) =>
    _Made(name, img.encodePng(image));

/// A photo whose difference hash is fixed by [index]. Indexes below 20 stay
/// more than 4 bits apart, so the duplicate check leaves them alone.
_Made _coded(String name, int index, {int width = 72, int height = 64}) {
  final bits = {index, index + 20, index + 40};
  final levels = List.generate(8, (_) => List<int>.filled(9, 0));
  for (var y = 0; y < 8; y++) {
    var level = 80;
    levels[y][0] = level;
    for (var x = 0; x < 8; x++) {
      final bit = y * 8 + x;
      level = bits.contains(bit)
          ? (level - 50).clamp(0, 255)
          : (level + 20).clamp(0, 255);
      levels[y][x + 1] = level;
    }
  }
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    final cellY = (y * 8 ~/ height).clamp(0, 7);
    for (var x = 0; x < width; x++) {
      final cellX = (x * 9 ~/ width).clamp(0, 8);
      final value = levels[cellY][cellX];
      image.setPixelRgb(x, y, value, value, value);
    }
  }
  return _encode(name, image);
}

_Made _flat() {
  final image = img.Image(width: 64, height: 48);
  img.fill(image, color: img.ColorRgb8(40, 40, 40));
  return _encode('flat.png', image);
}
