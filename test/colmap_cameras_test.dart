import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/colmap_cameras.dart';

const _little = Endian.little;

void main() {
  test(
    'reads camera centers, calibration and point errors from a binary model',
    () {
      final root = Directory.systemTemp.createTempSync('spg-cameras-bin-');
      addTearDown(() => root.deleteSync(recursive: true));

      final images = File(path.join(root.path, 'images.bin'));
      final pose = ByteData(64)
        ..setUint32(0, 7, _little)
        ..setFloat64(4, 0, _little)
        ..setFloat64(28, 1, _little)
        ..setFloat64(36, 3, _little)
        ..setFloat64(44, 4, _little)
        ..setFloat64(52, 5, _little)
        ..setUint32(60, 9, _little);
      _write(images, [
        _count(1),
        pose,
        utf8.encode('photo with spaces.jpg\u0000'),
        _count(0),
      ]);

      final calibration = ByteData(56)
        ..setUint32(0, 9, _little)
        ..setUint32(4, 1, _little) // PINHOLE
        ..setUint64(8, 1280, _little)
        ..setUint64(16, 720, _little)
        ..setFloat64(24, 1500, _little)
        ..setFloat64(32, 1490, _little)
        ..setFloat64(40, 577, _little)
        ..setFloat64(48, 344, _little);
      _write(File(path.join(root.path, 'cameras.bin')), [
        _count(1),
        calibration,
      ]);

      final tracked = ByteData(51)
        ..setFloat64(35, 0.25, _little)
        ..setUint64(43, 2, _little);
      final second = ByteData(51)
        ..setFloat64(35, 0.75, _little)
        ..setUint64(43, 2, _little);
      final unavailable = ByteData(51)..setFloat64(35, -1, _little);
      _write(File(path.join(root.path, 'points3D.bin')), [
        _count(3),
        tracked,
        Uint8List(16),
        second,
        Uint8List(16),
        unavailable,
      ]);

      final model = readColmapCameraModel(images.path);

      final frame = model.poses.single;
      expect(frame.name, 'photo with spaces.jpg');
      expect(frame.center, [3, 4, -5]);
      expect(frame.forward, [0, 0, 1]);
      final camera = model.intrinsics[frame.cameraId]!;
      expect(camera.model, 'PINHOLE');
      expect((camera.width, camera.height), (1280, 720));
      expect((camera.fx, camera.fy), (1500, 1490));
      expect(camera.principalPoint, (577, 344));
      expect(model.points, 3);
      expect(model.error, 0.5);
    },
  );
}

ByteData _count(int count) => ByteData(8)..setUint64(0, count, _little);

void _write(File file, List<Object> chunks) {
  final bytes = BytesBuilder();
  for (final chunk in chunks) {
    bytes.add(
      chunk is ByteData ? chunk.buffer.asUint8List() : chunk as List<int>,
    );
  }
  file.writeAsBytesSync(bytes.takeBytes());
}
