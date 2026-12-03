import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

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

/// The surface mesh the scene can show before texturing. The decimated mesh
/// is the one texturing will use. The raw surface is the fallback.
String? sceneMeshRelative(String outputPath) {
  for (final relative in _meshCandidates) {
    if (File(path.join(outputPath, relative)).existsSync()) return relative;
  }
  return null;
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
  Map<String, List<int>>? pageFiles,
}) async {
  final meshRelative = textured ? null : sceneMeshRelative(outputPath);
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

class SceneServer {
  SceneServer._(
    this._server,
    this._outputPath,
    this._files,
    this._textures, {
    required this._textured,
    required this._meshRelative,
  });

  final HttpServer _server;
  final String _outputPath;
  final Map<String, List<int>> _files;
  final Set<String> _textures;
  final bool _textured;
  final String? _meshRelative;

  Uri get page {
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _server.port,
      path: '/viewer/index.html',
      queryParameters: _textured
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
      if (urlPath.startsWith('/viewer/')) {
        final name = urlPath.substring('/viewer/'.length);
        if (!_pageName(name)) {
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

  bool _pageName(String name) {
    return _singleSegment(name) && _files.containsKey(name);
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
    if (!await file.exists()) return null;
    final root = path.normalize(
      await Directory(_outputPath).resolveSymbolicLinks(),
    );
    final String resolved;
    try {
      resolved = path.normalize(await file.resolveSymbolicLinks());
    } catch (_) {
      return null;
    }
    final prefix = root.endsWith(path.separator)
        ? root
        : '$root${path.separator}';
    if (resolved != root && !resolved.startsWith(prefix)) return null;
    return file;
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
