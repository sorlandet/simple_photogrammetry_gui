import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as path;

// Photo types copyImageFolder keeps. The count is the denominator of
// "31 of 33 photos aligned", so anything the app did not treat as a photo
// (and files a later step writes, such as project.nvm) stays out of it.
const photoExtensions = {'.png', '.jpg', '.jpeg', '.webp', '.heic', '.bmp'};

/// Shown when a poor alignment stops the job.
const alignmentReshootAdvice =
    'Reshoot with more overlap, walk around one object, and avoid plain or shiny surfaces.';

enum AlignmentLevel { good, limited, poor }

class AlignmentQuality {
  const AlignmentQuality({
    required this.registered,
    required this.photos,
    required this.points,
    required this.level,
  });

  /// Cameras COLMAP placed, the first field of images.bin.
  final int registered;

  /// Photos the job gave COLMAP.
  final int photos;

  /// Sparse 3D points, the first field of points3D.bin.
  final int points;

  final AlignmentLevel level;

  String get summary =>
      '${groupThousands(registered)} of ${groupThousands(photos)} photos aligned, ${groupThousands(points)} points';
}

/// "4,812" from 4812. The alignment line is shown to the user as is.
String groupThousands(int value) {
  final text = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
    buffer.write(text[i]);
  }
  return buffer.toString();
}

/// The worse of the two ratings wins, so a solid registration with almost no
/// points is still poor. Boundaries are exact: 70% and 500 points are limited,
/// 90% and 2,000 points are good. Compared in integers because 7/10 is not
/// exactly 0.7 in floating point.
///
/// A turntable that registered its frames keeps going when the cloud is thin.
/// A glossy object can align every photo and still have fewer than 500 points.
/// A turntable that missed the photos is still poor.
AlignmentLevel rateAlignment({
  required int registered,
  required int photos,
  required int points,
  bool turntable = false,
}) {
  final AlignmentLevel byPhotos;
  if (photos <= 0 || registered * 100 < photos * 70) {
    byPhotos = AlignmentLevel.poor;
  } else if (registered * 100 < photos * 90) {
    byPhotos = AlignmentLevel.limited;
  } else {
    byPhotos = AlignmentLevel.good;
  }
  final byPoints = points < 500
      ? AlignmentLevel.poor
      : points < 2000
      ? AlignmentLevel.limited
      : AlignmentLevel.good;
  if (turntable &&
      byPhotos != AlignmentLevel.poor &&
      byPoints == AlignmentLevel.poor) {
    return AlignmentLevel.limited;
  }
  return byPhotos.index > byPoints.index ? byPhotos : byPoints;
}

/// The line the job shows. A poor result is handed to the failure status,
/// which adds "Failed at camera alignment:".
String alignmentReport(AlignmentQuality quality, {bool turntable = false}) {
  return switch (quality.level) {
    AlignmentLevel.good => quality.summary,
    AlignmentLevel.limited =>
      turntable
          ? 'Limited alignment: ${quality.summary}. Continuing. The cloud is thin.'
          : 'Limited alignment: ${quality.summary}. Continuing. More overlap, or a walk around one object, would help.',
    AlignmentLevel.poor => '${quality.summary}. $alignmentReshootAdvice',
  };
}

int countPhotos(String directory) {
  final folder = Directory(directory);
  if (!folder.existsSync()) return 0;
  return folder.listSync().where((entity) {
    return entity is File &&
        photoExtensions.contains(path.extension(entity.path).toLowerCase());
  }).length;
}

/// Reads the counts from the sparse model [modelDirectory] (the folder that
/// holds images.bin and points3D.bin) and rates them against [photos].
/// COLMAP stores each count as a little-endian 64-bit integer at the start of
/// the file, so the rest of the model is not read. Returns null when either
/// file is missing or its count is not a plausible reconstruction.
AlignmentQuality? readAlignmentQuality(
  String modelDirectory,
  int photos, {
  bool turntable = false,
}) {
  final registered = _uint64Header(
    path.join(modelDirectory, 'images.bin'),
    max: 1000000,
  );
  final points = _uint64Header(
    path.join(modelDirectory, 'points3D.bin'),
    max: 500000000,
  );
  if (registered == null || points == null) return null;
  return AlignmentQuality(
    registered: registered,
    photos: photos,
    points: points,
    level: rateAlignment(
      registered: registered,
      photos: photos,
      points: points,
      turntable: turntable,
    ),
  );
}

int? _uint64Header(String filePath, {required int max}) {
  RandomAccessFile? handle;
  try {
    handle = File(filePath).openSync();
    final bytes = handle.readSync(8);
    if (bytes.length != 8) return null;
    final value = ByteData.sublistView(Uint8List.fromList(bytes))
        .getUint64(0, Endian.little);
    if (value > max) return null;
    return value;
  } catch (_) {
    return null;
  } finally {
    handle?.closeSync();
  }
}
