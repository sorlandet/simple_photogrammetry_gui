import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as path;

/// Drop this fraction from each end of an axis. 0.05 keeps the middle 90%.
const sparseFocusTrimFraction = 0.05;

/// Floaters in a splat ply sit further out than the sparse points, so the
/// fallback frame trims less.
const plyFocusTrimFraction = 0.01;

const _maxSamples = 200000;
const _frameFov = 55.0;

const _plyTypeSizes = {
  'char': 1,
  'uchar': 1,
  'int8': 1,
  'uint8': 1,
  'short': 2,
  'ushort': 2,
  'int16': 2,
  'uint16': 2,
  'int': 4,
  'uint': 4,
  'int32': 4,
  'uint32': 4,
  'float': 4,
  'float32': 4,
  'double': 8,
  'float64': 8,
};

/// COLMAP's model for a splat job, written beside the copied photos.
String sparseModelDirectory(String outputFolder) {
  return path.join(outputFolder, 'temp', 'images_scaled', '0');
}

class _Bounds {
  _Bounds(this.minimum, this.maximum);

  final List<double> minimum;
  final List<double> maximum;
}

/// The viewer turns an imported splat halfway around Z.
List<double> _viewerPoint(List<double> point) {
  return [-point[0], -point[1], point[2]];
}

_Bounds _viewerBounds(_Bounds source) {
  return _Bounds(
    [-source.maximum[0], -source.maximum[1], source.minimum[2]],
    [-source.minimum[0], -source.minimum[1], source.maximum[2]],
  );
}

(double, double) _trimmed(List<double> values, double trimFraction) {
  values.sort();
  final last = values.length - 1;
  final low = (last * trimFraction).floor();
  final high = (last * (1 - trimFraction)).ceil();
  return (values[low], values[high]);
}

class _ByteReader {
  _ByteReader(this._file);

  final RandomAccessFile _file;
  final Uint8List _buffer = Uint8List(1 << 20);
  int _offset = 0;
  int _length = 0;

  Uint8List read(int count) {
    final out = Uint8List(count);
    var filled = 0;
    while (filled < count) {
      if (_offset >= _length) {
        _length = _file.readIntoSync(_buffer);
        _offset = 0;
        if (_length == 0) {
          throw const FormatException('The splat could not be read');
        }
      }
      final take = math.min(count - filled, _length - _offset);
      out.setRange(filled, filled + take, _buffer, _offset);
      _offset += take;
      filled += take;
    }
    return out;
  }

  void skip(int count) {
    if (count <= 0) return;
    final unread = _length - _offset;
    if (count <= unread) {
      _offset += count;
      return;
    }
    final rest = count - unread;
    _offset = 0;
    _length = 0;
    _file.setPositionSync(_file.positionSync() + rest);
  }

  String readLine() {
    final bytes = <int>[];
    while (true) {
      final byte = read(1)[0];
      if (byte == 10) break;
      if (byte != 13) bytes.add(byte);
      if (bytes.length > 100000) {
        throw const FormatException('The splat could not be read');
      }
    }
    return String.fromCharCodes(bytes);
  }
}

/// Middle 90% of the sparse points. Null when the model is missing or unusable.
_Bounds? sparseSubjectBounds(String modelDirectory) {
  final file = File(path.join(modelDirectory, 'points3D.bin'));
  if (!file.existsSync()) return null;
  RandomAccessFile? handle;
  try {
    handle = file.openSync();
    final reader = _ByteReader(handle);
    final count = ByteData.sublistView(
      reader.read(8),
    ).getUint64(0, Endian.little);
    if (count > 50000000) return null;
    final every = math.max(1, (count / _maxSamples).ceil());
    final axes = [<double>[], <double>[], <double>[]];
    for (var index = 0; index < count; index++) {
      final record = reader.read(51);
      final data = ByteData.sublistView(record);
      final position = [
        data.getFloat64(8, Endian.little),
        data.getFloat64(16, Endian.little),
        data.getFloat64(24, Endian.little),
      ];
      final trackLength = data.getUint64(43, Endian.little);
      if (trackLength > 10000000) return null;
      reader.skip(trackLength * 8);
      if (index % every == 0 && position.every((value) => value.isFinite)) {
        for (var axis = 0; axis < 3; axis++) {
          axes[axis].add(position[axis]);
        }
      }
    }
    if (axes[0].length < 8) return null;
    final bounds = [
      _trimmed(axes[0], sparseFocusTrimFraction),
      _trimmed(axes[1], sparseFocusTrimFraction),
      _trimmed(axes[2], sparseFocusTrimFraction),
    ];
    return _Bounds(
      [bounds[0].$1, bounds[1].$1, bounds[2].$1],
      [bounds[0].$2, bounds[1].$2, bounds[2].$2],
    );
  } catch (_) {
    return null;
  } finally {
    handle?.closeSync();
  }
}

/// Mean COLMAP camera center. Null when the cameras cannot be read.
List<double>? meanCameraCenter(String modelDirectory) {
  final file = File(path.join(modelDirectory, 'images.bin'));
  if (!file.existsSync()) return null;
  RandomAccessFile? handle;
  try {
    handle = file.openSync();
    final reader = _ByteReader(handle);
    final count = ByteData.sublistView(
      reader.read(8),
    ).getUint64(0, Endian.little);
    if (count == 0 || count > 1000000) return null;
    final centers = <List<double>>[];
    for (var index = 0; index < count; index++) {
      final record = reader.read(64);
      final data = ByteData.sublistView(record);
      final quaternion = [
        data.getFloat64(4, Endian.little),
        data.getFloat64(12, Endian.little),
        data.getFloat64(20, Endian.little),
        data.getFloat64(28, Endian.little),
      ];
      final translation = [
        data.getFloat64(36, Endian.little),
        data.getFloat64(44, Endian.little),
        data.getFloat64(52, Endian.little),
      ];
      final center = _cameraCenter(quaternion, translation);
      if (center == null) return null;
      centers.add(center);
      var named = false;
      for (var byte = 0; byte < 4096; byte++) {
        if (reader.read(1)[0] == 0) {
          named = true;
          break;
        }
      }
      if (!named) return null;
      final points = ByteData.sublistView(
        reader.read(8),
      ).getUint64(0, Endian.little);
      if (points > 100000000) return null;
      reader.skip(points * 24);
    }
    if (centers.isEmpty) return null;
    return [
      for (var axis = 0; axis < 3; axis++)
        centers.map((center) => center[axis]).reduce((a, b) => a + b) /
            centers.length,
    ];
  } catch (_) {
    return null;
  } finally {
    handle?.closeSync();
  }
}

/// COLMAP stores the world-to-camera pose. The center is `-R^T t`.
List<double>? _cameraCenter(List<double> quaternion, List<double> translation) {
  var qw = quaternion[0];
  var qx = quaternion[1];
  var qy = quaternion[2];
  var qz = quaternion[3];
  final norm = math.sqrt(qw * qw + qx * qx + qy * qy + qz * qz);
  if (!norm.isFinite || norm < 1e-12) return null;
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
      -(rotation[0][axis] * translation[0] +
          rotation[1][axis] * translation[1] +
          rotation[2][axis] * translation[2]),
  ];
  if (!center.every((value) => value.isFinite)) return null;
  return center;
}

_Bounds _plyBounds(String plyPath) {
  final file = File(plyPath);
  if (!file.existsSync()) {
    throw FileSystemException('The result is missing', plyPath);
  }
  RandomAccessFile? handle;
  try {
    handle = file.openSync();
    final reader = _ByteReader(handle);
    if (reader.readLine() != 'ply') {
      throw const FormatException('The splat could not be read');
    }
    var encoding = '';
    var count = 0;
    var element = '';
    final properties = <(String, String)>[];
    while (true) {
      final line = reader.readLine().trim();
      final fields = line.split(RegExp(r'\s+'));
      if (fields.isNotEmpty && fields.first == 'format' && fields.length >= 2) {
        encoding = fields[1];
      } else if (fields.length == 3 && fields.first == 'element') {
        element = fields[1];
        if (element == 'vertex') count = int.parse(fields[2]);
      } else if (element == 'vertex' &&
          fields.isNotEmpty &&
          fields.first == 'property') {
        if (fields.length != 3 || !_plyTypeSizes.containsKey(fields[1])) {
          throw const FormatException('The splat could not be read');
        }
        properties.add((fields[2], fields[1]));
      } else if (line == 'end_header') {
        break;
      }
    }
    if (encoding != 'ascii' && encoding != 'binary_little_endian') {
      throw const FormatException('The splat could not be read');
    }
    final names = properties.map((property) => property.$1).toSet();
    if (count <= 0 ||
        count > 200000000 ||
        !names.containsAll(['x', 'y', 'z'])) {
      throw const FormatException('The splat could not be read');
    }
    final axesOf = ['x', 'y', 'z'].map((name) {
      return properties.indexWhere((property) => property.$1 == name);
    }).toList();
    final minimum = [double.infinity, double.infinity, double.infinity];
    final maximum = [
      double.negativeInfinity,
      double.negativeInfinity,
      double.negativeInfinity,
    ];
    final samples = [<double>[], <double>[], <double>[]];
    final every = math.max(1, (count / _maxSamples).ceil());

    void include(List<double> position, int index) {
      if (!position.every((value) => value.isFinite)) return;
      for (var axis = 0; axis < 3; axis++) {
        minimum[axis] = math.min(minimum[axis], position[axis]);
        maximum[axis] = math.max(maximum[axis], position[axis]);
        if (index % every == 0) samples[axis].add(position[axis]);
      }
    }

    if (encoding == 'binary_little_endian') {
      final offsets = <int>[];
      var rowSize = 0;
      for (final property in properties) {
        offsets.add(rowSize);
        rowSize += _plyTypeSizes[property.$2]!;
      }
      for (var index = 0; index < count; index++) {
        final row = reader.read(rowSize);
        final data = ByteData.sublistView(row);
        final position = [
          for (final axis in axesOf)
            _plyNumber(data, offsets[axis], properties[axis].$2),
        ];
        include(position, index);
      }
    } else {
      for (var index = 0; index < count; index++) {
        final fields = reader.readLine().trim().split(RegExp(r'\s+'));
        if (fields.length < properties.length) {
          throw const FormatException('The splat could not be read');
        }
        include([for (final axis in axesOf) double.parse(fields[axis])], index);
      }
    }
    if (!minimum.every((value) => value.isFinite) || !maximum.every((value) => value.isFinite)) {
      throw const FormatException('The splat could not be read');
    }
    if (samples[0].length >= 100) {
      for (var axis = 0; axis < 3; axis++) {
        final trimmed = _trimmed(samples[axis], plyFocusTrimFraction);
        minimum[axis] = trimmed.$1;
        maximum[axis] = trimmed.$2;
      }
    }
    return _Bounds(minimum, maximum);
  } on FormatException {
    rethrow;
  } on FileSystemException {
    rethrow;
  } catch (_) {
    throw const FormatException('The splat could not be read');
  } finally {
    handle?.closeSync();
  }
}

double _plyNumber(ByteData data, int offset, String type) {
  switch (type) {
    case 'float':
    case 'float32':
      return data.getFloat32(offset, Endian.little);
    case 'double':
    case 'float64':
      return data.getFloat64(offset, Endian.little);
    default:
      throw const FormatException('The splat could not be read');
  }
}

/// Experience Settings for SuperSplat Viewer. The camera frames the object.
Map<String, Object?> splatViewerSettings({
  required String plyPath,
  required String outputFolder,
}) {
  final visible = _viewerBounds(_plyBounds(plyPath));
  final model = sparseModelDirectory(outputFolder);
  final focus = sparseSubjectBounds(model);
  final framed = focus == null ? visible : _viewerBounds(focus);
  final target = [
    for (var axis = 0; axis < 3; axis++)
      (framed.minimum[axis] + framed.maximum[axis]) / 2,
  ];
  var halfDiagonal = 0.0;
  for (var axis = 0; axis < 3; axis++) {
    final half = (framed.maximum[axis] - framed.minimum[axis]) / 2;
    halfDiagonal += half * half;
  }
  final radius = math.max(math.sqrt(halfDiagonal), 0.01);
  final padding = focus == null ? 1.12 : 1.35;
  final distance = radius / math.sin(_frameFov / 2 * math.pi / 180) * padding;
  final cameras = meanCameraCenter(model);
  // A walk all the way around leaves the average camera on the object.
  var direction = cameras == null
      ? const [0.0, 0.0, -1.0]
      : [
          for (var axis = 0; axis < 3; axis++)
            _viewerPoint(cameras)[axis] - target[axis],
        ];
  var directionLength = math.sqrt(
    direction.map((value) => value * value).reduce((a, b) => a + b),
  );
  if (directionLength < 1e-12) {
    direction = const [0.0, 0.0, -1.0];
    directionLength = 1;
  }
  final position = [
    for (var axis = 0; axis < 3; axis++)
      target[axis] + direction[axis] / directionLength * distance,
  ];
  return {
    'version': 2,
    'tonemapping': 'aces',
    'highPrecisionRendering': false,
    'background': {
      'color': [0.067, 0.067, 0.067],
    },
    'postEffectSettings': {
      'sharpness': {'enabled': false, 'amount': 0},
      'bloom': {'enabled': false, 'intensity': 0.1, 'blurLevel': 2},
      'grading': {
        'enabled': false,
        'brightness': 1,
        'contrast': 1,
        'saturation': 1,
        'tint': [1, 1, 1],
      },
      'vignette': {
        'enabled': false,
        'intensity': 0.5,
        'inner': 0.3,
        'outer': 0.75,
        'curvature': 1,
      },
      'fringing': {'enabled': false, 'intensity': 0.5},
    },
    'animTracks': <Object?>[],
    'cameras': [
      {
        'initial': {'position': position, 'target': target, 'fov': _frameFov},
      },
    ],
    'annotations': <Object?>[],
    'startMode': 'default',
  };
}
