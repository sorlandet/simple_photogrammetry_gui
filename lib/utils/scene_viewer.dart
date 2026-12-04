import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/colmap_cameras.dart';
import 'package:simple_photogrammetry_gui/utils/openmvs_images.dart';
import 'package:simple_photogrammetry_gui/utils/turntable_masks.dart';

const texturedObjName = 'textured.obj';
const texturedMtlName = 'textured.mtl';

const _pageAssetNames = [
  'index.html',
  'three.module.js',
  'MTLLoader.js',
  'OBJLoader.js',
  'PLYLoader.js',
  'OrbitControls.js',
  'LICENSE',
];

const meshPreviewName = 'mesh.ply';
const _tsdfMeshRelative = 'experiments/tsdf.ply';
const _advancingFrontMeshRelative = 'temp/advancing_front.ply';
const denseCloudName = 'model_dense.ply';

File denseCloudFile(String outputPath) =>
    File(path.join(outputPath, 'temp', denseCloudName));

const _meshCandidates = [
  'temp/model_surface_decimated.ply',
  'temp/model_surface.ply',
];

const _requiredPageAssets = [
  'index.html',
  'three.module.js',
  'MTLLoader.js',
  'OBJLoader.js',
  'OrbitControls.js',
];

Map<String, List<int>>? _bundled;
Map<String, List<int>>? _bundledColmap;

const _sparseFiles = ['cameras.bin', 'images.bin', 'points3D.bin'];
const _colmapViewerAssets = [
  'colmap.html',
  'project.js',
  'project.css',
  'component.js',
  'main-DqNPpubC.js',
  'viewer.css',
  'assets/parser.worker-BJ1oNftR.js',
  'COLMAP_LICENSE.txt',
  'THIRD_PARTY_LICENSES.txt',
];

/// The surface mesh the scene can show before texturing. The decimated mesh
/// is the one texturing will use. The raw surface is the fallback.
String? sceneMeshRelative(String outputPath) {
  for (final relative in _meshCandidates) {
    if (File(path.join(outputPath, relative)).existsSync()) return relative;
  }
  return null;
}

String? tsdfMeshRelative(String outputPath) {
  if (outputPath.isEmpty) return null;
  final mesh = File(path.join(outputPath, _tsdfMeshRelative));
  return mesh.existsSync() ? _tsdfMeshRelative : null;
}

File _denseSparseImages(String outputPath) {
  final directory = path.join(outputPath, 'temp', 'dense', 'sparse');
  final binary = File(path.join(directory, 'images.bin'));
  return binary.existsSync()
      ? binary
      : File(path.join(directory, 'images.txt'));
}

bool advancingFrontInputsReady(String outputPath) =>
    outputPath.isNotEmpty &&
    denseCloudFile(outputPath).statSync().size > 0 &&
    _denseSparseImages(outputPath).statSync().size > 0;

String? advancingFrontMeshRelative(String outputPath) {
  if (!advancingFrontInputsReady(outputPath)) return null;
  final mesh = File(path.join(outputPath, _advancingFrontMeshRelative))
      .statSync();
  if (mesh.size <= 0 ||
      mesh.modified.isBefore(denseCloudFile(outputPath).lastModifiedSync()) ||
      mesh.modified.isBefore(
        _denseSparseImages(outputPath).lastModifiedSync(),
      )) {
    return null;
  }
  return _advancingFrontMeshRelative;
}

/// True when the project has the textured mesh the scene page can open.
bool texturedMeshReady(String outputPath) {
  return File(path.join(outputPath, texturedObjName)).existsSync() &&
      File(path.join(outputPath, texturedMtlName)).existsSync();
}

/// Basenames named by `map_Kd` that sit in the project directory itself.
/// A path, a `..` segment, or a flag with no file is left out.
Set<String> sceneTextureNames(String mtl) {
  final names = <String>{};
  for (final raw in mtl.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final lower = line.toLowerCase();
    const keyword = 'map_kd';
    if (!lower.startsWith(keyword)) continue;
    if (lower.length > keyword.length) {
      final boundary = lower[keyword.length];
      if (boundary != ' ' && boundary != '\t') continue;
    }
    final name = _mapKdFile(line.substring(keyword.length));
    if (name != null) names.add(name);
  }
  return names;
}

String? _mapKdFile(String rest) {
  final tokens = rest
      .trim()
      .split(RegExp(r'\s+'))
      .where((token) => token.isNotEmpty)
      .toList();
  if (tokens.isEmpty) return null;
  final name = tokens.last;
  if (name.startsWith('-')) return null;
  if (name.contains('/') || name.contains('\\') || name.contains('..')) {
    return null;
  }
  if (name == '.' || name.isEmpty) return null;
  return name;
}

/// The bundled Three.js page. Tests pass their own bytes instead.
Future<Map<String, List<int>>> bundledSceneFiles() async {
  final cached = _bundled;
  if (cached != null) return cached;
  final files = <String, List<int>>{};
  for (final name in _pageAssetNames) {
    final data = await rootBundle.load('assets/scene_viewer/$name');
    files[name] = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
  }
  _bundled = files;
  return files;
}

/// Serves the scene page and the selected mesh on 127.0.0.1.
/// A textured preview streams the OBJ, its MTL and the MTL's `map_Kd` files.
Future<SceneServer> startSceneViewer(
  String outputPath, {
  required bool textured,
  bool tsdf = false,
  bool advancingFront = false,
  File? rimMesh,
  Map<String, List<int>>? pageFiles,
}) async {
  final meshRelative = rimMesh != null
      ? (rimMesh.existsSync()
            ? path.relative(rimMesh.path, from: outputPath)
            : null)
      : textured
      ? null
      : advancingFront
      ? advancingFrontMeshRelative(outputPath)
      : tsdf
      ? tsdfMeshRelative(outputPath)
      : sceneMeshRelative(outputPath);
  if (textured ? !texturedMeshReady(outputPath) : meshRelative == null) {
    throw StateError(
      textured ? 'The textured mesh is missing' : 'The mesh is missing',
    );
  }
  final files = pageFiles ?? await bundledSceneFiles();
  for (final name in _requiredPageAssets) {
    if (!files.containsKey(name)) {
      throw StateError('The scene viewer is missing');
    }
  }
  final textures = textured
      ? sceneTextureNames(
          await File(path.join(outputPath, texturedMtlName)).readAsString(),
        )
      : <String>{};
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final live = SceneServer._(
    server,
    outputPath,
    files,
    textures,
    textured: textured,
    meshRelative: meshRelative,
  );
  server.listen(live._handle);
  return live;
}

/// Serves only the OpenMVS artifacts used by the Dense dashboard.
Future<SceneServer> startDenseViewer(String outputPath) async {
  final files = Map.of(await bundledSceneFiles());
  for (final name in ['dense.html', 'dense.js', 'dense_data.js']) {
    final data = await rootBundle.load('assets/scene_viewer/$name');
    files[name] = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
  }
  final artifacts = <String, File>{};
  final root = await Directory(outputPath).resolveSymbolicLinks();
  final temp = path.join(outputPath, 'temp');
  Future<Map<String, String>> catalog(
    String directory,
    String route,
    RegExp names,
  ) async {
    final folder = Directory(directory);
    if (!await folder.exists() ||
        !path.isWithin(root, await folder.resolveSymbolicLinks())) {
      return {};
    }
    final entries = <String, String>{};
    await for (final entity in folder.list(followLinks: false)) {
      final name = path.basename(entity.path);
      if (entity is! File || !names.hasMatch(name)) continue;
      final url = Uri(pathSegments: ['', 'dense', route, name]).toString();
      artifacts['/dense/$route/$name'] = entity;
      entries[name] = url;
    }
    return entries;
  }

  final depthName = RegExp(r'^depth(\d+)\.dmap$');
  final maps = await catalog(temp, 'maps', depthName);
  final images = await catalog(
    path.join(temp, 'dense', 'images'),
    'images',
    RegExp(r'\.(png|jpe?g|webp|bmp)$', caseSensitive: false),
  );
  final masks = await catalog(
    path.join(temp, openMvsMasksFolderName),
    'masks',
    RegExp(r'\.mask\.png$', caseSensitive: false),
  );
  int mapId(String filename) => int.parse(depthName.firstMatch(filename)![1]!);
  final orderedMaps = maps.keys.toList()
    ..sort((a, b) => mapId(a).compareTo(mapId(b)));
  final mapIndices = {
    for (final (index, name) in orderedMaps.indexed) mapId(name): index,
  };
  final cloud = denseCloudFile(outputPath);
  const cloudUrl = '/model/$denseCloudName';
  if (await cloud.exists()) artifacts[cloudUrl] = cloud;
  final archivePath = path.join(temp, 'model_dense.mvs');
  final views = await Isolate.run(() {
    try {
      final archive = File(archivePath).resolveSymbolicLinksSync();
      return path.isWithin(root, archive)
          ? readOpenMvsImages(archive)
          : <OpenMvsImage>[];
    } on FileSystemException {
      return <OpenMvsImage>[];
    }
  });
  final manifest = utf8.encode(
    jsonEncode({
      'cloud': artifacts.containsKey(cloudUrl) ? cloudUrl : null,
      'maps': orderedMaps.map((name) => maps[name]).toList(),
      'images': images,
      'masks': masks,
      'views': [
        for (final view in views)
          {'name': view.name, 'map': mapIndices[view.id]},
      ],
    }),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final live = SceneServer._(
    server,
    outputPath,
    files,
    const {},
    textured: false,
    meshRelative: null,
    pageAsset: 'dense.html',
    artifacts: artifacts,
    catalogPath: '/dense/catalog.json',
    catalog: manifest,
  );
  server.listen(live._handle);
  return live;
}

bool sparseViewerReady(File imagesFile) =>
    path.basename(imagesFile.path) == 'images.bin' &&
    _sparseFiles.every(
      (name) =>
          File(path.join(imagesFile.parent.path, name)).statSync().size > 0,
    );

Future<Map<String, List<int>>> bundledColmapViewerFiles() async {
  final cached = _bundledColmap;
  if (cached != null) return cached;
  final files = <String, List<int>>{};
  for (final name in _colmapViewerAssets) {
    final data = await rootBundle.load('assets/colmap_viewer/$name');
    files[name] = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
  }
  return _bundledColmap = files;
}

/// Serves the selected binary reconstruction and its prepared source images.
Future<SceneServer> startSparseViewer(
  String outputPath,
  File imagesFile,
) async {
  final root = await Directory(outputPath).resolveSymbolicLinks();
  Future<bool> inside(File file) async {
    try {
      return await file.exists() &&
          path.isWithin(root, await file.resolveSymbolicLinks());
    } on FileSystemException {
      return false;
    }
  }

  if (!sparseViewerReady(imagesFile)) {
    throw StateError('The binary COLMAP model is missing');
  }
  final artifacts = <String, File>{};
  final model = <String, String>{};
  for (final name in [..._sparseFiles, 'rigs.bin', 'frames.bin']) {
    final file = File(path.join(imagesFile.parent.path, name));
    if (await inside(file)) {
      final url = '/colmap/model/$name';
      artifacts[url] = file;
      model[name] = url;
    } else if (_sparseFiles.contains(name)) {
      throw StateError('The COLMAP model must be inside the project');
    }
  }
  final imagesPath = artifacts[model['images.bin']]!.path;
  final views = await Isolate.run(() => readColmapPoses(File(imagesPath)));
  final photos = <String, Map<String, String>>{};
  final prepared = path.join(outputPath, 'temp', 'images_scaled');
  for (final view in views) {
    final id = view.imageId;
    final segments = view.name.split('/');
    if (id == null ||
        view.name.contains('\\') ||
        segments.any(
          (segment) => segment.isEmpty || segment == '.' || segment == '..',
        ) ||
        !RegExp(
          r'\.(png|jpe?g|webp|bmp)$',
          caseSensitive: false,
        ).hasMatch(view.name)) {
      continue;
    }
    final image = File(path.joinAll([prepared, ...segments]));
    if (!await inside(image)) continue;
    final url = '/colmap/photos/$id';
    artifacts[url] = image;
    photos['$id'] = {'name': view.name, 'url': url};
  }

  final files = await bundledColmapViewerFiles();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final live = SceneServer._(
    server,
    outputPath,
    files,
    const {},
    textured: false,
    meshRelative: null,
    pageAsset: 'colmap.html',
    artifacts: artifacts,
    catalogPath: '/colmap/catalog.json',
    catalog: utf8.encode(jsonEncode({'model': model, 'photos': photos})),
  );
  server.listen(live._handle);
  return live;
}

class SceneServer {
  SceneServer._(
    this._server,
    this._outputPath,
    this._files,
    this._textures, {
    required this._textured,
    required this._meshRelative,
    String pageAsset = 'index.html',
    Map<String, File>? artifacts,
    String? catalogPath,
    List<int>? catalog,
  }) : _pageAsset = pageAsset,
       _artifacts = artifacts,
       _catalogPath = catalogPath,
       _catalog = catalog;

  final HttpServer _server;
  final String _outputPath;
  final Map<String, List<int>> _files;
  final Set<String> _textures;
  final bool _textured;
  final String? _meshRelative;
  final String _pageAsset;
  final Map<String, File>? _artifacts;
  final String? _catalogPath;
  final List<int>? _catalog;

  Uri get page {
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _server.port,
      path: '/viewer/$_pageAsset',
      queryParameters: _catalogPath != null
          ? null
          : _textured
          ? const {
              'obj': '/model/$texturedObjName',
              'mtl': '/model/$texturedMtlName',
            }
          : const {'ply': '/model/$meshPreviewName'},
    );
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.method != 'GET') {
        response.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      final urlPath = request.uri.path;
      if (urlPath == _catalogPath) {
        _sendBytes(response, _catalog, ContentType.json);
        return;
      }
      // Uri.path preserves escaped filenames on some platforms. Match the
      // decoded segments to the allowlist, including spaces and # in photos.
      if (_artifacts != null) {
        final file = _artifacts['/${request.uri.pathSegments.join('/')}'];
        if (file != null && await _insideProject(file)) {
          await _sendFile(response, file);
          return;
        }
      }
      if (urlPath.startsWith('/viewer/')) {
        final name = urlPath.substring('/viewer/'.length);
        if (!_files.containsKey(name)) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        _sendBytes(response, _files[name], _typeFor(name));
        return;
      }
      if (urlPath.startsWith('/model/')) {
        final name = urlPath.substring('/model/'.length);
        final file = await _modelFile(name);
        if (file == null) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        await _sendFile(response, file);
        return;
      }
      response.statusCode = HttpStatus.notFound;
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
    } finally {
      await response.close();
    }
  }

  Future<File?> _modelFile(String name) async {
    if (!_singleSegment(name)) return null;
    late final File file;
    if (name == meshPreviewName) {
      final relative = _meshRelative;
      if (relative == null) return null;
      file = File(path.join(_outputPath, relative));
    } else if (_textured &&
        (name == texturedObjName ||
            name == texturedMtlName ||
            _textures.contains(name))) {
      file = File(path.join(_outputPath, name));
    } else {
      return null;
    }
    return await _insideProject(file) ? file : null;
  }

  Future<bool> _insideProject(File file) async {
    if (!await file.exists()) return false;
    final root = path.normalize(
      await Directory(_outputPath).resolveSymbolicLinks(),
    );
    final String resolved;
    try {
      resolved = path.normalize(await file.resolveSymbolicLinks());
    } catch (_) {
      return false;
    }
    final prefix = root.endsWith(path.separator)
        ? root
        : '$root${path.separator}';
    return resolved.startsWith(prefix);
  }

  bool _singleSegment(String name) {
    return name.isNotEmpty &&
        !name.contains('/') &&
        !name.contains('\\') &&
        !name.contains('..');
  }

  ContentType _typeFor(String name) {
    switch (path.extension(name).toLowerCase()) {
      case '.html':
        return ContentType('text', 'html', charset: 'utf-8');
      case '.js':
        return ContentType('text', 'javascript', charset: 'utf-8');
      case '.css':
        return ContentType('text', 'css', charset: 'utf-8');
      case '.png':
        return ContentType('image', 'png');
      case '.jpg':
      case '.jpeg':
        return ContentType('image', 'jpeg');
      case '.obj':
      case '.mtl':
      case '.txt':
        return ContentType('text', 'plain', charset: 'utf-8');
      case '.ply':
        return ContentType.binary;
      default:
        return ContentType.binary;
    }
  }

  void _sendBytes(HttpResponse response, List<int>? bytes, ContentType type) {
    if (bytes == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    response.headers.contentType = type;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.contentLength = bytes.length;
    response.add(bytes);
  }

  Future<void> _sendFile(HttpResponse response, File file) async {
    response.headers.contentType = _typeFor(path.basename(file.path));
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.contentLength = await file.length();
    await response.addStream(file.openRead());
  }
}
