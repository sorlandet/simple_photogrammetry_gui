import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/buffered_file_reader.dart';

class ColmapPose {
  const ColmapPose(
    this.name,
    this.cameraId,
    this.center,
    this.rotation, {
    this.imageId,
  });

  final String name;
  final int cameraId;
  final List<double> center;
  final List<List<double>> rotation;
  final int? imageId;

  List<double> get forward => rotation[2];
}

class ColmapIntrinsics {
  const ColmapIntrinsics(this.model, this.width, this.height, this.parameter);

  final String model;
  final int width;
  final int height;
  final List<double> parameter;

  int? get _focalCount =>
      _cameraModels.where((entry) => entry.$1 == model).firstOrNull?.$3;

  double? get fx =>
      _focalCount == null || _focalCount == 0 ? null : parameter[0];
  double? get fy => _focalCount == 2 ? parameter[1] : fx;

  (double, double)? get principalPoint {
    final offset = _focalCount;
    if (offset == null || offset == 0) return null;
    return (parameter[offset], parameter[offset + 1]);
  }
}

// COLMAP writes a model ID and an implicit number of doubles for each camera.
// Entries are indexed by ID. The last field counts the focal parameters.
const _cameraModels = [
  ('SIMPLE_PINHOLE', 3, 1),
  ('PINHOLE', 4, 2),
  ('SIMPLE_RADIAL', 4, 1),
  ('RADIAL', 5, 1),
  ('OPENCV', 8, 2),
  ('OPENCV_FISHEYE', 8, 2),
  ('FULL_OPENCV', 12, 2),
  ('FOV', 5, 2),
  ('SIMPLE_RADIAL_FISHEYE', 4, 1),
  ('RADIAL_FISHEYE', 5, 1),
  ('THIN_PRISM_FISHEYE', 12, 2),
  ('RAD_TAN_THIN_PRISM_FISHEYE', 16, 2),
  ('SIMPLE_DIVISION', 4, 1),
  ('DIVISION', 5, 2),
  ('SIMPLE_FISHEYE', 3, 1),
  ('FISHEYE', 4, 2),
  ('EUCM', 6, 2),
  ('EQUIRECTANGULAR', 2, 0),
  ('SKEWED_PINHOLE', 5, 2),
];

class ColmapCameraModel {
  const ColmapCameraModel(this.poses, this.intrinsics, this.points, this.error);

  final List<ColmapPose> poses;
  final Map<int, ColmapIntrinsics> intrinsics;
  final int? points;
  final double? error;
}

ColmapCameraModel readColmapCameraModel(String imagesPath) {
  final images = File(imagesPath);
  final poses = readColmapPoses(images);
  final extension = path.extension(imagesPath);
  final intrinsics = _readIntrinsics(
    File(path.join(images.parent.path, 'cameras$extension')),
  );
  final (points, error) = _readPoints(
    File(path.join(images.parent.path, 'points3D$extension')),
  );
  return ColmapCameraModel(poses, intrinsics, points, error);
}

const _little = Endian.little;
final _space = RegExp(r'\s+');

/// Reads the cameras' poses without loading their feature observations.
List<ColmapPose> readColmapPoses(File images) {
  try {
    if (path.extension(images.path) == '.txt') {
      final lines = images
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('#'))
          .toList();
      final poses = <ColmapPose>[];
      for (var i = 0; i < lines.length; i += 2) {
        if (i == lines.length - 1 && lines[i].trim().isEmpty) break;
        final row = lines[i].trim().split(_space);
        if (row.length < 10) return const [];
        final values = row.sublist(1, 8).map(double.parse).toList();
        poses.add(
          _pose(
            row.skip(9).join(' '),
            int.parse(row[8]),
            values,
            imageId: int.parse(row[0]),
          ),
        );
      }
      return poses;
    }
    return _readBinary(images, (reader) {
      final count = _headerCount(reader, 1000000);
      return List.generate(count, (_) {
        final data = ByteData.sublistView(reader.read(64));
        final values = [
          for (var offset = 4; offset < 60; offset += 8)
            data.getFloat64(offset, _little),
        ];
        final name = <int>[];
        while (true) {
          final byte = reader.read(1).single;
          if (byte == 0) break;
          if (name.length >= 4096) {
            throw const FormatException('Invalid image name');
          }
          name.add(byte);
        }
        final points = _headerCount(reader, 100000000);
        reader.skip(points * 24);
        return _pose(
          utf8.decode(name),
          data.getUint32(60, _little),
          values,
          imageId: data.getUint32(0, _little),
        );
      });
    });
  } on Exception {
    return const [];
  }
}

T _readBinary<T>(File file, T Function(BufferedFileReader) read) {
  final handle = file.openSync();
  try {
    return read(BufferedFileReader(handle));
  } finally {
    handle.closeSync();
  }
}

int _headerCount(BufferedFileReader reader, int max) {
  final count = ByteData.sublistView(reader.read(8)).getUint64(0, _little);
  if (count < 0 || count > max) {
    throw const FormatException('Invalid COLMAP count');
  }
  return count;
}

Map<int, ColmapIntrinsics> _readIntrinsics(File file) {
  final cameras = <int, ColmapIntrinsics>{};
  try {
    if (path.extension(file.path) == '.txt') {
      for (final line in file.readAsLinesSync()) {
        final value = line.trim();
        if (value.isEmpty || value.startsWith('#')) continue;
        final row = value.split(_space);
        if (row.length < 4) throw const FormatException('Invalid calibration');
        final model = _cameraModels
            .where((entry) => entry.$1 == row[1])
            .firstOrNull;
        if (model == null || row.length != 4 + model.$2) continue;
        cameras[int.parse(row[0])] = ColmapIntrinsics(
          row[1],
          int.parse(row[2]),
          int.parse(row[3]),
          row.skip(4).map(double.parse).toList(),
        );
      }
    } else {
      _readBinary(file, (reader) {
        final count = _headerCount(reader, 1000000);
        for (var i = 0; i < count; i++) {
          final header = ByteData.sublistView(reader.read(24));
          final modelId = header.getUint32(4, _little);
          // An unknown model has an unknown record size.
          if (modelId >= _cameraModels.length) break;
          final (name, count, _) = _cameraModels[modelId];
          final data = ByteData.sublistView(reader.read(count * 8));
          cameras[header.getUint32(0, _little)] = ColmapIntrinsics(
            name,
            header.getUint64(8, _little),
            header.getUint64(16, _little),
            [for (var i = 0; i < count; i++) data.getFloat64(i * 8, _little)],
          );
        }
      });
    }
  } on Exception {
    return const {};
  }
  cameras.removeWhere(
    (_, camera) =>
        camera.width <= 0 ||
        camera.height <= 0 ||
        camera.parameter.any((value) => !value.isFinite),
  );
  return cameras;
}

(int?, double?) _readPoints(File file) {
  final errors = <double>[];
  var count = 0;
  try {
    if (path.extension(file.path) == '.txt') {
      for (final line in file.readAsLinesSync()) {
        final value = line.trim();
        if (value.isEmpty || value.startsWith('#')) continue;
        final row = value.split(_space);
        if (row.length < 8) throw const FormatException('Invalid sparse point');
        count++;
        final error = double.parse(row[7]);
        if (error >= 0 && error.isFinite && row.length >= 12) errors.add(error);
      }
    } else {
      _readBinary(file, (reader) {
        count = _headerCount(reader, 500000000);
        // Very large models still show the exact point count.
        if (count > 2000000) return;
        for (var i = 0; i < count; i++) {
          final point = ByteData.sublistView(reader.read(51));
          final error = point.getFloat64(35, _little);
          final observations = point.getUint64(43, _little);
          if (observations < 0 || observations > 1000000) {
            throw const FormatException('Invalid sparse point track');
          }
          if (observations >= 2 && error >= 0 && error.isFinite) {
            errors.add(error);
          }
          reader.skip(observations * 8);
        }
      });
    }
  } on Exception {
    return (null, null);
  }
  if (errors.isEmpty) return (count, null);
  errors.sort();
  final middle = errors.length ~/ 2;
  return (
    count,
    errors.length.isOdd
        ? errors[middle]
        : (errors[middle - 1] + errors[middle]) / 2,
  );
}

/// COLMAP stores the world-to-camera pose. The center is `-R^T t`.
ColmapPose _pose(
  String name,
  int cameraId,
  List<double> values, {
  required int imageId,
}) {
  var qw = values[0];
  var qx = values[1];
  var qy = values[2];
  var qz = values[3];
  final norm = math.sqrt(qw * qw + qx * qx + qy * qy + qz * qz);
  if (!norm.isFinite || norm < 1e-12 || name.isEmpty) {
    throw const FormatException('Invalid camera pose');
  }
  qw /= norm;
  qx /= norm;
  qy /= norm;
  qz /= norm;
  final rotation = [
    [
      1 - 2 * (qy * qy + qz * qz),
      2 * (qx * qy - qz * qw),
      2 * (qx * qz + qy * qw),
    ],
    [
      2 * (qx * qy + qz * qw),
      1 - 2 * (qx * qx + qz * qz),
      2 * (qy * qz - qx * qw),
    ],
    [
      2 * (qx * qz - qy * qw),
      2 * (qy * qz + qx * qw),
      1 - 2 * (qx * qx + qy * qy),
    ],
  ];
  final center = [
    for (var axis = 0; axis < 3; axis++)
      -(rotation[0][axis] * values[4] +
          rotation[1][axis] * values[5] +
          rotation[2][axis] * values[6]),
  ];
  if (!center.every((value) => value.isFinite)) {
    throw const FormatException('Invalid camera position');
  }
  return ColmapPose(name, cameraId, center, rotation, imageId: imageId);
}
