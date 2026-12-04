import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('map_Kd names a file in the project directory', () {
    expect(
      sceneTextureNames('''
newmtl a
map_Kd textured_material0000_map_Kd.png
map_Ka skip.png
# map_Kd comment.png
map_Kd -s 1 1 1 albedo.png
map_Kd ../secret.png
map_Kd /etc/passwd
map_Kd nested/tex.png
map_bump bump.png
'''),
      {'textured_material0000_map_Kd.png', 'albedo.png'},
    );
  });

  test('a missing mesh does not start a viewer', () async {
    final root = Directory.systemTemp.createTempSync('spg-scene-missing-');
    addTearDown(() => root.deleteSync(recursive: true));
    expect(texturedMeshReady(root.path), isFalse);
    await expectLater(
      startSceneViewer(root.path, textured: false, pageFiles: _page()),
      throwsStateError,
    );
    await File(path.join(root.path, texturedObjName)).writeAsString('o');
    expect(texturedMeshReady(root.path), isFalse);
  });

  test('the rim preview serves its own generated PLY', () async {
    final root = Directory.systemTemp.createTempSync('spg-rim-preview-');
    addTearDown(() => root.deleteSync(recursive: true));
    final pipeline = File(path.join(root.path, 'temp', 'model_surface.ply'))
      ..createSync(recursive: true)
      ..writeAsStringSync('pipeline surface');
    final profile =
        File(path.join(root.path, 'temp', 'wheel_analysis', 'rim.ply'))
          ..createSync(recursive: true)
          ..writeAsStringSync('fitted rim');
    final server = await startSceneViewer(
      root.path,
      textured: false,
      rimMesh: profile,
      pageFiles: _page(),
    );
    addTearDown(server.close);
    expect(
      utf8.decode(
        (await http(server.page.replace(path: '/model/mesh.ply'))).body,
      ),
      'fitted rim',
    );
    expect(pipeline.readAsStringSync(), 'pipeline surface');
  });

  test('the scene page and the textured mesh are the only responses', () async {
    final root = Directory.systemTemp.createTempSync('spg-scene-');
    final outside = Directory.systemTemp.createTempSync('spg-scene-out-');
    addTearDown(() {
      root.deleteSync(recursive: true);
      outside.deleteSync(recursive: true);
    });
    final obj = File(path.join(root.path, texturedObjName));
    await obj.writeAsBytes(const [0, 255, 10, 13, 65]);
    await File(path.join(root.path, texturedMtlName))
        .writeAsString('newmtl a\nmap_Kd albedo.png\nmap_Kd linked.png\n');
    final png = File(path.join(root.path, 'albedo.png'));
    await png.writeAsBytes(const [137, 80, 78, 71, 1]);
    await File(path.join(root.path, 'notes.txt')).writeAsString('secret');
    await File(path.join(root.path, 'temp', 'model_surface.ply'))
        .create(recursive: true);
    final linked = File(path.join(outside.path, 'secret.png'));
    await linked.writeAsBytes(const [9, 9, 9]);
    Link(path.join(root.path, 'linked.png')).createSync(linked.path);

    SceneServer? server;
    addTearDown(() async => server?.close());
    server = await startSceneViewer(
      root.path,
      textured: true,
      pageFiles: _page(),
    );
    final page = server.page;

    expect(page.host, '127.0.0.1');
    expect(page.path, '/viewer/index.html');
    expect(page.queryParameters['obj'], '/model/textured.obj');
    expect(page.queryParameters['mtl'], '/model/textured.mtl');

    final html = await http(page);
    expect(html.status, 200);
    expect(utf8.decode(html.body), contains('three.module.js'));
    expect(html.headers['cache-control'], 'no-store');
    expect(
      utf8.decode(
        (await http(page.replace(path: '/viewer/OBJLoader.js'))).body,
      ),
      contains('OBJLoader'),
    );

    expect(
      (await http(page.replace(path: '/model/textured.obj'))).body,
      obj.readAsBytesSync(),
    );
    expect(
      utf8.decode((await http(page.replace(path: '/model/textured.mtl'))).body),
      contains('albedo.png'),
    );
    expect(
      (await http(page.replace(path: '/model/albedo.png'))).body,
      png.readAsBytesSync(),
    );
    expect((await http(page.replace(path: '/model/notes.txt'))).status, 404);
    expect((await http(page.replace(path: '/model/linked.png'))).status, 404);
    expect((await http(page.replace(path: '/secret'))).status, 404);
    expect((await http(page.replace(path: '/viewer/missing.js'))).status, 404);
    expect((await http(page, method: 'POST')).status, 405);
    expect(await rawStatus(page, '/model/../secret.png'), 404);
    expect(await rawStatus(page, '/model/%2e%2e/secret.png'), 404);
    expect(await rawStatus(page, '/model/textured.obj/../../secret.png'), 404);
    expect((await http(page.replace(path: '/model/mesh.ply'))).status, 404);
  });

  test('Mesh shows the bare geometry even after texturing', () async {
    final root = Directory.systemTemp.createTempSync('spg-scene-ply-');
    addTearDown(() => root.deleteSync(recursive: true));
    final ply = File(
      path.join(root.path, 'temp', 'model_surface_decimated.ply'),
    );
    ply.parent.createSync(recursive: true);
    await ply.writeAsBytes(const [112, 108, 121, 10]);
    await File(path.join(root.path, 'temp', 'model_surface.ply'))
        .writeAsBytes(const [1]);
    await expectLater(
      startSceneViewer(root.path, textured: true, pageFiles: _page()),
      throwsStateError,
    );
    await File(path.join(root.path, texturedObjName)).writeAsString('o');
    await File(path.join(root.path, texturedMtlName)).writeAsString('newmtl a');

    SceneServer? server;
    addTearDown(() async => server?.close());
    server = await startSceneViewer(
      root.path,
      textured: false,
      pageFiles: _page(),
    );
    final page = server.page;
    expect(page.queryParameters['ply'], '/model/mesh.ply');
    expect(page.queryParameters.containsKey('obj'), isFalse);
    expect(
      (await http(page.replace(path: '/model/mesh.ply'))).body,
      ply.readAsBytesSync(),
    );
    expect((await http(page.replace(path: '/model/notes.txt'))).status, 404);
    expect((await http(page.replace(path: '/model/textured.obj'))).status, 404);
  });

  test('the bundled page is the offline Three.js viewer', () async {
    final files = await bundledSceneFiles();
    expect(utf8.decode(files['index.html']!), contains('three.module.js'));
    expect(utf8.decode(files['LICENSE']!), contains('MIT License'));
    expect(files['three.module.js']!.length, greaterThan(100000));
    expect(utf8.decode(files['OBJLoader.js']!), contains('three.module.js'));
    expect(utf8.decode(files['PLYLoader.js']!), contains('three.module.js'));
    expect(utf8.decode(files['MTLLoader.js']!), contains('three.module.js'));
    expect(utf8.decode(files['OrbitControls.js']!), contains('OrbitControls'));
  });

  test(
    'the TSDF preview streams its experiment mesh in the existing viewer',
    () async {
      final root = Directory.systemTemp.createTempSync('spg-scene-tsdf-');
      addTearDown(() => root.deleteSync(recursive: true));
      final regular = File(path.join(root.path, 'temp', 'model_surface.ply'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
      await expectLater(
        startSceneViewer(
          root.path,
          textured: false,
          tsdf: true,
          pageFiles: _page(),
        ),
        throwsStateError,
      );
      final tsdf = File(path.join(root.path, 'experiments', 'tsdf.ply'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([2]);

      final server = await startSceneViewer(
        root.path,
        textured: false,
        tsdf: true,
        pageFiles: _page(),
      );
      addTearDown(server.close);
      final page = server.page;
      expect(page.path, '/viewer/index.html');
      expect(
        (await http(page.replace(path: '/model/mesh.ply'))).body,
        tsdf.readAsBytesSync(),
      );
      expect(regular.readAsBytesSync(), [1]);
    },
  );

  test(
    'advancing front gets its own mesh preview and expires when Dense changes',
    () async {
      final root = Directory.systemTemp.createTempSync('spg-advancing-front-');
      addTearDown(() => root.deleteSync(recursive: true));
      File save(String name, int value) =>
          File(path.join(root.path, 'temp', name))
            ..createSync(recursive: true)
            ..writeAsBytesSync([value]);
      final cloud = save('model_dense.ply', 1);
      save('dense/sparse/images.bin', 2);
      final primary = save('model_surface.ply', 3);
      save('advancing_front.ply', 4);
      final server = await startSceneViewer(
        root.path,
        textured: false,
        advancingFront: true,
        pageFiles: _page(),
      );
      addTearDown(server.close);
      expect((await http(server.page.replace(path: '/model/mesh.ply'))).body, [
        4,
      ]);
      expect(primary.readAsBytesSync(), [3]);
      cloud.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 1)));
      expect(advancingFrontMeshRelative(root.path), isNull);
    },
  );

  test(
    'Dense serves depth maps, prepared photos, masks and the cloud',
    () async {
      final root = Directory.systemTemp.createTempSync('spg-dense-');
      addTearDown(() => root.deleteSync(recursive: true));
      File artifact(String relative, int value) =>
          File(path.join(root.path, 'temp', relative))
            ..createSync(recursive: true)
            ..writeAsBytesSync([value]);
      artifact('model_dense.ply', 1);
      artifact('depth0004.dmap', 4);
      artifact('depth0009.dmap', 9);
      artifact('dense/images/frame #1.png', 2);
      artifact('openmvs_masks/frame #1.mask.png', 3);
      artifact('model_dense.mvs', 0).writeAsBytesSync(_denseArchive());
      Link(path.join(root.path, 'temp', 'depth0999.dmap'))
          .createSync(Platform.resolvedExecutable);

      final server = await startDenseViewer(root.path);
      addTearDown(server.close);
      final page = server.page;
      expect(page.path, '/viewer/dense.html');
      final html = await http(page);
      expect(html.status, 200);
      expect(utf8.decode(html.body), contains('dense.js'));

      Future<({int status, List<int> body, Map<String, String> headers})> get(
        String url,
      ) => http(page.resolve(url));

      final result = await get('/dense/catalog.json');
      expect(result.status, 200);
      final catalog = jsonDecode(utf8.decode(result.body)) as Map;
      expect(catalog['cloud'], '/model/model_dense.ply');
      expect(catalog['views'], [
        {'name': 'frame #1.png', 'map': 1},
        {'name': 'frame #0.png', 'map': 0},
      ]);
      expect(catalog['maps'], [
        '/dense/maps/depth0004.dmap',
        '/dense/maps/depth0009.dmap',
      ]);
      expect((await get(catalog['cloud'] as String)).body, [1]);
      expect((await get((catalog['maps'] as List).first as String)).body, [4]);
      expect(
        (await get((catalog['images'] as Map)['frame #1.png'] as String)).body,
        [2],
      );
      expect(
        (await get((catalog['masks'] as Map)['frame #1.mask.png'] as String))
            .body,
        [3],
      );
      expect((await get('/model/model_dense.mvs')).status, 404);
      expect((await get('/dense/maps/depth0999.dmap')).status, 404);
      expect((await get('/dense/images/../../model_dense.mvs')).status, 404);
    },
  );

  test(
    'COLMAP serves the sparse model and only its referenced photos',
    () async {
      final root = Directory.systemTemp.createTempSync('spg-colmap-viewer-');
      addTearDown(() => root.deleteSync(recursive: true));
      final outside = Directory.systemTemp.createTempSync(
        'spg-colmap-outside-',
      );
      addTearDown(() => outside.deleteSync(recursive: true));
      File artifact(String relative, List<int> bytes) =>
          File(path.join(root.path, 'temp', relative))
            ..createSync(recursive: true)
            ..writeAsBytesSync(bytes);
      const model = 'colmap_features/sparse';
      final images = artifact('$model/images.bin', _colmapImages());
      artifact('$model/cameras.bin', [1]);
      artifact('$model/points3D.bin', [2]);
      artifact('$model/rigs.bin', [3]);
      artifact('colmap_features/database.db', [4]);
      artifact('images_scaled/frame #1.jpg', [5]);
      artifact('images_scaled/unrelated.jpg', [9]);
      artifact('outside.jpg', [9]);
      final linked = File(path.join(outside.path, 'outside.jpg'))
        ..writeAsBytesSync([9]);
      Link(path.join(root.path, 'temp', 'images_scaled', 'linked.jpg'))
          .createSync(linked.path);

      final server = await startSparseViewer(root.path, images);
      addTearDown(server.close);
      final page = server.page;
      expect(page.path, '/viewer/colmap.html');
      expect((await http(page)).status, 200);
      final manifest = jsonDecode(
        utf8.decode((await http(page.resolve('/colmap/catalog.json'))).body),
      ) as Map;
      expect(manifest['model'], {
        'cameras.bin': '/colmap/model/cameras.bin',
        'images.bin': '/colmap/model/images.bin',
        'points3D.bin': '/colmap/model/points3D.bin',
        'rigs.bin': '/colmap/model/rigs.bin',
      });
      expect(manifest['photos'], {
        '45': {'name': 'frame #1.jpg', 'url': '/colmap/photos/45'},
      });
      expect((await http(page.resolve('/colmap/photos/45'))).body, [5]);
      expect((await http(page.resolve('/colmap/model/points3D.bin'))).body, [
        2,
      ]);
      expect(
        (await http(page.resolve('/colmap/model/database.db'))).status,
        404,
      );
      expect((await http(page.resolve('/colmap/photos/46'))).status, 404);
      expect((await http(page.resolve('/colmap/photos/47'))).status, 404);
      expect(
        (await http(page.resolve('/colmap/photos/unrelated.jpg'))).status,
        404,
      );
      expect(
        (await http(page.resolve('/viewer/assets/parser.worker-BJ1oNftR.js')))
            .status,
        200,
      );
    },
  );
}

List<int> _colmapImages() {
  final count = ByteData(8)..setUint64(0, 3, Endian.little);
  final bytes = BytesBuilder()..add(count.buffer.asUint8List());
  for (final (id, name) in [
    (45, 'frame #1.jpg'),
    (46, 'linked.jpg'),
    (47, '../outside.jpg'),
  ]) {
    final pose = ByteData(64)
      ..setUint32(0, id, Endian.little)
      ..setFloat64(4, 1, Endian.little)
      ..setUint32(60, 1, Endian.little);
    bytes.add(pose.buffer.asUint8List());
    bytes.add(utf8.encode(name));
    bytes.addByte(0);
    bytes.add(Uint8List(8));
  }
  return bytes.takeBytes();
}

/// OpenMVS interface v8. Point observations index this image table's order.
List<int> _denseArchive() {
  final bytes = BytesBuilder();
  void integer(int value, int width) {
    final data = ByteData(width);
    if (width == 4) {
      data.setUint32(0, value, Endian.little);
    } else {
      data.setUint64(0, value, Endian.little);
    }
    bytes.add(data.buffer.asUint8List());
  }

  void string(String value) {
    final encoded = utf8.encode(value);
    integer(encoded.length, 8);
    bytes.add(encoded);
  }

  bytes.add(utf8.encode('MVSI'));
  integer(8, 4);
  integer(0, 4);
  integer(1, 8); // Platform.
  string('platform');
  integer(1, 8); // Camera.
  string('pinhole');
  string('RGB');
  bytes.add(Uint8List(8 + 21 * 8 + 1));
  integer(1, 8); // Pose.
  bytes.add(Uint8List(12 * 8));
  integer(2, 8); // Images in point-observation order.
  for (final (name, id) in [
    ('dense/images/frame #1.png', 9),
    (r'dense\images\frame #0.png', 4),
  ]) {
    string(name);
    string('');
    bytes.add(Uint8List(3 * 4)); // Platform, camera and pose IDs.
    integer(id, 4); // Global image ID; maps use this in the filename.
    bytes.add(Uint8List(3 * 4)); // Depth range.
    integer(0, 8); // Neighbor scores.
  }
  return bytes.takeBytes();
}

Map<String, List<int>> _page() {
  return {
    'index.html': utf8.encode('<!doctype html>three.module.js'),
    'three.module.js': utf8.encode('export const THREE = {};'),
    'MTLLoader.js': utf8.encode(
      "export { MTLLoader } from './three.module.js';",
    ),
    'OBJLoader.js': utf8.encode('export class OBJLoader {}'),
    'OrbitControls.js': utf8.encode('export class OrbitControls {}'),
    'LICENSE': utf8.encode('MIT'),
  };
}

/// [target] is written on the request line as given, so a `..` segment is
/// not removed before the server sees it.
Future<int> rawStatus(Uri page, String target) async {
  final socket = await Socket.connect(
    page.host,
    page.port,
    timeout: const Duration(seconds: 2),
  );
  socket.write(
    'GET $target HTTP/1.0\r\nHost: ${page.host}\r\nConnection: close\r\n\r\n',
  );
  final data = await socket.fold<List<int>>(
    <int>[],
    (all, chunk) => all..addAll(chunk),
  );
  await socket.close();
  final headerEnd = data.indexOf(10);
  final statusLine = utf8.decode(data.sublist(0, headerEnd)).trim();
  return int.parse(statusLine.split(' ')[1]);
}

/// Speaks HTTP itself. The test binding replaces HttpClient and would not
/// reach the viewer.
Future<({int status, Map<String, String> headers, List<int> body})> http(
  Uri url, {
  String method = 'GET',
}) async {
  final socket = await Socket.connect(
    url.host,
    url.port,
    timeout: const Duration(seconds: 2),
  );
  final query = url.query.isEmpty ? '' : '?${url.query}';
  final target = url.path.isEmpty ? '/' : url.path;
  socket.write(
    '$method $target$query HTTP/1.0\r\nHost: ${url.host}\r\nConnection: close\r\n\r\n',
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
  final lines = header.split('\r\n');
  final headers = <String, String>{};
  for (final line in lines.skip(1)) {
    final split = line.indexOf(':');
    if (split < 0) continue;
    headers[line.substring(0, split).toLowerCase()] = line
        .substring(split + 1)
        .trim();
  }
  return (
    status: int.parse(lines.first.split(' ')[1]),
    headers: headers,
    body: Uint8List.fromList(data.sublist(headerEnd + 4)),
  );
}
