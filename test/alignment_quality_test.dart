import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/alignment_quality.dart';

void _writeCount(String filePath, int count) {
  final data = ByteData(8)..setUint64(0, count, Endian.little);
  File(filePath).writeAsBytesSync(data.buffer.asUint8List());
}

void main() {
  group('rateAlignment', () {
    test('under 70% of photos or under 500 points is poor', () {
      expect(
        rateAlignment(registered: 69, photos: 100, points: 5000),
        AlignmentLevel.poor,
      );
      expect(
        rateAlignment(registered: 100, photos: 100, points: 499),
        AlignmentLevel.poor,
      );
      expect(
        rateAlignment(registered: 0, photos: 9, points: 8),
        AlignmentLevel.poor,
      );
    });

    test('70% and 500 points are limited, and the worse rating wins', () {
      expect(
        rateAlignment(registered: 70, photos: 100, points: 5000),
        AlignmentLevel.limited,
      );
      expect(
        rateAlignment(registered: 100, photos: 100, points: 500),
        AlignmentLevel.limited,
      );
      expect(
        rateAlignment(registered: 89, photos: 100, points: 5000),
        AlignmentLevel.limited,
      );
      expect(
        rateAlignment(registered: 100, photos: 100, points: 1999),
        AlignmentLevel.limited,
      );
      // 7 of 9 is 77%, which on its own is limited, but 8 points make it poor.
      expect(
        rateAlignment(registered: 7, photos: 9, points: 8),
        AlignmentLevel.poor,
      );
    });

    test('90% and 2,000 points are good', () {
      expect(
        rateAlignment(registered: 90, photos: 100, points: 2000),
        AlignmentLevel.good,
      );
      expect(
        rateAlignment(registered: 11, photos: 11, points: 4757),
        AlignmentLevel.good,
      );
      expect(
        rateAlignment(registered: 11, photos: 12, points: 4757),
        AlignmentLevel.good,
      );
    });

    test('a turntable with every frame and a thin cloud continues', () {
      expect(
        rateAlignment(registered: 22, photos: 22, points: 109, turntable: true),
        AlignmentLevel.limited,
      );
      expect(
        rateAlignment(registered: 22, photos: 22, points: 109),
        AlignmentLevel.poor,
      );
      expect(
        rateAlignment(registered: 10, photos: 20, points: 109, turntable: true),
        AlignmentLevel.poor,
      );
    });
  });

  test('the report names the counts and, when poor, the reshoot advice', () {
    const good = AlignmentQuality(
      registered: 31,
      photos: 33,
      points: 4812,
      level: AlignmentLevel.good,
    );
    expect(good.summary, '31 of 33 photos aligned, 4,812 points');
    expect(alignmentReport(good), good.summary);

    const poor = AlignmentQuality(
      registered: 4,
      photos: 20,
      points: 120,
      level: AlignmentLevel.poor,
    );
    expect(alignmentReport(poor), contains(alignmentReshootAdvice));
    expect(
      alignmentReport(poor),
      contains('4 of 20 photos aligned, 120 points'),
    );

    const thin = AlignmentQuality(
      registered: 22,
      photos: 22,
      points: 109,
      level: AlignmentLevel.limited,
    );
    expect(
      alignmentReport(thin, turntable: true),
      'Limited alignment: 22 of 22 photos aligned, 109 points. Continuing. The cloud is thin.',
    );
  });

  test('counts are read from the headers of the sparse model', () async {
    final root = await Directory.systemTemp.createTemp('spg-align-');
    addTearDown(() => root.delete(recursive: true));
    final model = Directory(path.join(root.path, 'sparse', '0'))
      ..createSync(recursive: true);
    final images = Directory(path.join(root.path, 'images'))..createSync();
    // Counts measured on the Sceaux Castle run: 11 of 11 photos, 4,757 points.
    _writeCount(path.join(model.path, 'images.bin'), 11);
    _writeCount(path.join(model.path, 'points3D.bin'), 4757);
    for (var i = 0; i < 11; i++) {
      await File(path.join(images.path, '100_$i.png')).writeAsString('photo');
    }
    await File(path.join(images.path, 'notes.txt'))
        .writeAsString('not a photo');

    final quality = readAlignmentQuality(model.path, countPhotos(images.path))!;

    expect(countPhotos(images.path), 11);
    expect(quality.registered, 11);
    expect(quality.points, 4757);
    expect(quality.level, AlignmentLevel.good);
    expect(quality.summary, '11 of 11 photos aligned, 4,757 points');

    // Counts measured on the rims run: 7 of 9 photos, 8 points.
    _writeCount(path.join(model.path, 'images.bin'), 7);
    _writeCount(path.join(model.path, 'points3D.bin'), 8);
    final rims = readAlignmentQuality(model.path, 9)!;
    expect(rims.level, AlignmentLevel.poor);
    expect(rims.summary, '7 of 9 photos aligned, 8 points');

    await File(path.join(model.path, 'points3D.bin')).delete();
    expect(readAlignmentQuality(model.path, 11), isNull);
  });
}
