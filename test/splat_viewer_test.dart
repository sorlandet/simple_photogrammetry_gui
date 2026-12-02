import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/splat_frame.dart';
import 'package:simple_photogrammetry_gui/utils/splat_viewer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(closeSplatViewers);

  test('the first view frames the middle 90% from the average camera', () {
    final root = Directory.systemTemp.createTempSync('spg-frame-');
    addTearDown(() => root.deleteSync(recursive: true));
    final model = Directory(sparseModelDirectory(root.path));
    model.createSync(recursive: true);
    // Nineteen points on the subject, plus one far point at each end.
    final points = [
      [-1000.0, 0.0, 0.0],
      for (var i = 0; i < 19; i++) [10.0, 0.0, 0.0],
      [1000.0, 0.0, 0.0],
    ];
    writePoints(path.join(model.path, 'points3D.bin'), points);
    // Identity pose. Translation -C puts the camera at (10, 0, 4).
    writeImages(path.join(model.path, 'images.bin'), [
      image(1, 0, 0, 0, -10, 0, -4),
    ]);
    File(path.join(root.path, 'export.ply')).writeAsStringSync(
      asciiPly([
        [0, 0, 0],
        [1, 0, 0],
      ]),
    );

    final initial = cameraOf(
      splatViewerSettings(
        plyPath: path.join(root.path, 'export.ply'),
        outputFolder: root.path,
      ),
    );
    expect(initial.target, near([-10, 0, 0]));
    expect(initial.position, near([-10, 0, 0.029236687697702705]));
    expect(initial.fov, 55);
  });

  test('a full orbit falls back to the world axis', () {
    final root = Directory.systemTemp.createTempSync('spg-orbit-');
    addTearDown(() => root.deleteSync(recursive: true));
    final model = Directory(sparseModelDirectory(root.path));
    model.createSync(recursive: true);
    writePoints(path.join(model.path, 'points3D.bin'), [
      for (var i = 0; i < 8; i++) [0.0, 0.0, 0.0],
    ]);
    writeImages(path.join(model.path, 'images.bin'), [
      image(1, 0, 0, 0, 0, 0, 0),
    ]);
    File(path.join(root.path, 'export.ply')).writeAsStringSync(
      asciiPly([
        [0, 0, 0],
      ]),
    );

    final initial = cameraOf(
      splatViewerSettings(
        plyPath: path.join(root.path, 'export.ply'),
        outputFolder: root.path,
      ),
    );
    expect(initial.position, near([0, 0, -0.029236687697702705]));
  });

  test('without a sparse model the ply itself is framed', () {
    final root = Directory.systemTemp.createTempSync('spg-ply-');
    addTearDown(() => root.deleteSync(recursive: true));
    final ply = File(path.join(root.path, 'export.ply'));
    ply.writeAsStringSync(
      asciiPly([
        [0, 0, 0],
        [2, 0, 0],
      ]),
    );

    final initial = cameraOf(
      splatViewerSettings(plyPath: ply.path, outputFolder: root.path),
    );
    expect(initial.target, near([-1, 0, 0]));
    expect(initial.position, near([-1, 0, -2.4255622386242246]));
  });

  test('a binary splat frames the same way as text', () {
    final root = Directory.systemTemp.createTempSync('spg-bin-');
    addTearDown(() => root.deleteSync(recursive: true));
    final ply = File(path.join(root.path, 'export.ply'));
    ply.writeAsBytesSync(
      binaryPly([
        [0, 0, 0],
        [2, 0, 0],
      ]),
    );

    final initial = cameraOf(
      splatViewerSettings(plyPath: ply.path, outputFolder: root.path),
    );
    expect(initial.target, near([-1, 0, 0]));
  });

  test('the average camera is the mean of the recovered centers', () {
    final root = Directory.systemTemp.createTempSync('spg-cams-');
    addTearDown(() => root.deleteSync(recursive: true));
    final images = File(path.join(root.path, 'images.bin'));
    writeImages(images.path, [
      image(1, 0, 0, 0, 0, 0, 0),
      image(1, 0, 0, 0, -4, 0, 0),
    ]);
    expect(meanCameraCenter(root.path), near([2, 0, 0]));

    // 180 degrees around Y and translation (1, 0, 0) puts the center at (1, 0, 0).
    writeImages(images.path, [image(0, 0, 1, 0, 1, 0, 0)]);
    expect(meanCameraCenter(root.path), near([1, 0, 0]));
  });

  test('a point track is skipped before the next point', () {
    final root = Directory.systemTemp.createTempSync('spg-track-');
    addTearDown(() => root.deleteSync(recursive: true));
    final model = Directory(sparseModelDirectory(root.path));
    model.createSync(recursive: true);
    writePoints(path.join(model.path, 'points3D.bin'), [
      for (var i = 0; i < 8; i++) [5.0, 0.0, 0.0],
    ], trackedFirst: true);
    File(path.join(root.path, 'export.ply')).writeAsStringSync(
      asciiPly([
        [0, 0, 0],
      ]),
    );

    final initial = cameraOf(
      splatViewerSettings(
        plyPath: path.join(root.path, 'export.ply'),
        outputFolder: root.path,
      ),
    );
    expect(initial.target, near([-5, 0, 0]));
  });

  test('a ply that is not a splat is reported', () {
    final root = Directory.systemTemp.createTempSync('spg-bad-');
    addTearDown(() => root.deleteSync(recursive: true));
    final ply = File(path.join(root.path, 'export.ply'));
    ply.writeAsStringSync('hello');
    expect(
      () => splatViewerSettings(plyPath: ply.path, outputFolder: root.path),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => splatViewerSettings(
        plyPath: path.join(root.path, 'missing.ply'),
        outputFolder: root.path,
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('the viewer is served on this computer and nothing else is', () async {
    final root = Directory.systemTemp.createTempSync('spg-serve-');
    addTearDown(() => root.deleteSync(recursive: true));
    final ply = File(path.join(root.path, 'export.ply'));
    ply.writeAsBytesSync(
      binaryPly([
        [0, 0, 0],
        [2, 0, 0],
      ]),
    );
    final opened = <Uri>[];
    final page = await openSplatViewer(
      ply.path,
      launch: (url) async => opened.add(url),
      viewerFiles: {
        'index.html': utf8.encode('<!doctype html>viewer'),
        'index.css': utf8.encode('body{}'),
        'index.js': utf8.encode('export function main() {}'),
        'LICENSE': utf8.encode('MIT'),
      },
    );
    final again = await openSplatViewer(
      ply.path,
      launch: (url) async => opened.add(url),
      viewerFiles: {'index.html': utf8.encode('unused')},
    );

    expect(page.host, '127.0.0.1');
    expect(page.path, '/viewer/index.html');
    expect(page.queryParameters['content'], '/scene.ply');
    expect(page.queryParameters['settings'], '/settings.json');
    expect(page.queryParameters.containsKey('nofx'), isTrue);
    expect(page.queryParameters.containsKey('noanim'), isTrue);
    expect(again.port, page.port);
    expect(opened, [page, again]);

    expect(utf8.decode((await http(page)).body), contains('viewer'));
    expect(
      utf8.decode((await http(page.replace(path: '/viewer/index.js'))).body),
      contains('main'),
    );
    expect(
      (await http(page.replace(path: '/scene.ply'))).body,
      ply.readAsBytesSync(),
    );
    final settings = jsonDecode(
      utf8.decode(
        (await http(page.replace(query: '', path: '/settings.json'))).body,
      ),
    );
    expect(settings['cameras'][0]['initial']['target'][0], closeTo(-1, 1e-9));
    expect((await http(page.replace(path: '/secret'))).status, 404);
    expect(
      (await http(page.replace(path: '/viewer/index.js.map'))).status,
      404,
    );
    expect((await http(page, method: 'POST')).status, 405);
  });

  test('the bundled viewer is the offline SuperSplat page', () async {
    final files = await bundledViewerFiles();
    expect(utf8.decode(files['index.html']!), contains('SuperSplat Viewer'));
    expect(utf8.decode(files['LICENSE']!), contains('MIT License'));
    expect(files['index.js']!.length, greaterThan(1000000));
    expect(files['index.css'], isNotEmpty);
  });
}

class _Camera {
  _Camera(this.position, this.target, this.fov);

  final List<double> position;
  final List<double> target;
  final double fov;
}

_Camera cameraOf(Map<String, Object?> settings) {
  final cameras = settings['cameras']! as List;
  final initial = (cameras.first as Map)['initial'] as Map;
  return _Camera(
    (initial['position'] as List).cast<double>(),
    (initial['target'] as List).cast<double>(),
    (initial['fov'] as num).toDouble(),
  );
}

Matcher near(List<double> expected) {
  return predicate<List<double>>((actual) {
    if (actual.length != expected.length) return false;
    for (var i = 0; i < actual.length; i++) {
      if ((actual[i] - expected[i]).abs() > 1e-9) return false;
    }
    return true;
  }, expected.toString());
}

({double qw, double qx, double qy, double qz, double tx, double ty, double tz})
image(
  double qw,
  double qx,
  double qy,
  double qz,
  double tx,
  double ty,
  double tz,
) {
  return (qw: qw, qx: qx, qy: qy, qz: qz, tx: tx, ty: ty, tz: tz);
}

void writeImages(
  String filePath,
  List<
    ({
      double qw,
      double qx,
      double qy,
      double qz,
      double tx,
      double ty,
      double tz,
    })
  >
  cameras,
) {
  final bytes = BytesBuilder();
  bytes.add(_u64(cameras.length));
  for (final camera in cameras) {
    final record = ByteData(64);
    record.setUint32(0, 1, Endian.little);
    record.setFloat64(4, camera.qw, Endian.little);
    record.setFloat64(12, camera.qx, Endian.little);
    record.setFloat64(20, camera.qy, Endian.little);
    record.setFloat64(28, camera.qz, Endian.little);
    record.setFloat64(36, camera.tx, Endian.little);
    record.setFloat64(44, camera.ty, Endian.little);
    record.setFloat64(52, camera.tz, Endian.little);
    record.setUint32(60, 1, Endian.little);
    bytes.add(record.buffer.asUint8List());
    bytes.add(utf8.encode('a.jpg'));
    bytes.add([0]);
    bytes.add(_u64(0));
  }
  File(filePath).writeAsBytesSync(bytes.takeBytes());
}

void writePoints(
  String filePath,
  List<List<double>> points, {
  bool trackedFirst = false,
}) {
  final bytes = BytesBuilder();
  bytes.add(_u64(points.length));
  for (var i = 0; i < points.length; i++) {
    final record = ByteData(51);
    record.setUint64(0, i, Endian.little);
    record.setFloat64(8, points[i][0], Endian.little);
    record.setFloat64(16, points[i][1], Endian.little);
    record.setFloat64(24, points[i][2], Endian.little);
    record.setFloat64(35, 0, Endian.little);
    final track = trackedFirst && i == 0 ? 1 : 0;
    record.setUint64(43, track, Endian.little);
    bytes.add(record.buffer.asUint8List());
    if (track == 1) bytes.add(List.filled(8, 0xff));
  }
  File(filePath).writeAsBytesSync(bytes.takeBytes());
}

Uint8List _u64(int value) {
  final data = ByteData(8)..setUint64(0, value, Endian.little);
  return data.buffer.asUint8List();
}

String asciiPly(List<List<double>> vertices) {
  final body = vertices
      .map((vertex) => '${vertex[0]} ${vertex[1]} ${vertex[2]}')
      .join('\n');
  return 'ply\nformat ascii 1.0\nelement vertex ${vertices.length}\n'
      'property float x\nproperty float y\nproperty float z\n'
      'end_header\n$body\n';
}

Uint8List binaryPly(List<List<double>> vertices) {
  final bytes = BytesBuilder();
  bytes.add(
    utf8.encode(
      'ply\nformat binary_little_endian 1.0\n'
      'element vertex ${vertices.length}\n'
      'property float x\nproperty float y\nproperty float z\n'
      'property uchar red\nend_header\n',
    ),
  );
  for (final vertex in vertices) {
    final row = ByteData(13);
    row.setFloat32(0, vertex[0], Endian.little);
    row.setFloat32(4, vertex[1], Endian.little);
    row.setFloat32(8, vertex[2], Endian.little);
    row.setUint8(12, 9);
    bytes.add(row.buffer.asUint8List());
  }
  return bytes.toBytes();
}

/// Speaks HTTP itself. The test binding replaces HttpClient and would not
/// reach the viewer.
Future<({int status, List<int> body})> http(
  Uri url, {
  String method = 'GET',
}) async {
  final socket = await Socket.connect(url.host, url.port);
  final query = url.query.isEmpty ? '' : '?${url.query}';
  socket.write(
    '$method ${url.path}$query HTTP/1.0\r\nHost: ${url.host}\r\nConnection: close\r\n\r\n',
  );
  final data = await socket.fold<List<int>>(
    <int>[],
    (all, chunk) => all..addAll(chunk),
  );
  await socket.close();
  var headerEnd = -1;
  for (var i = 0; i < data.length - 3; i++) {
    if (data[i] == 13 &&
        data[i + 1] == 10 &&
        data[i + 2] == 13 &&
        data[i + 3] == 10) {
      headerEnd = i;
      break;
    }
  }
  final header = utf8.decode(data.sublist(0, headerEnd));
  return (
    status: int.parse(header.split(' ')[1]),
    body: data.sublist(headerEnd + 4),
  );
}
