import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/splat_frame.dart';
import 'package:url_launcher/url_launcher.dart';

const _viewerAssetNames = ['index.html', 'index.css', 'index.js', 'LICENSE'];

final Map<String, _SplatViewerServer> _open = {};
Map<String, List<int>>? _bundled;

/// Serves the bundled viewer and [plyPath] on 127.0.0.1, then opens the page.
/// The same ply keeps its server, so a second click does not start another one.
Future<Uri> openSplatViewer(
  String plyPath, {
  Future<void> Function(Uri url)? launch,
  Map<String, List<int>>? viewerFiles,
}) async {
  final settings = await Isolate.run(
    () => jsonEncode(
      splatViewerSettings(
        plyPath: plyPath,
        outputFolder: path.dirname(plyPath),
      ),
    ),
  );
  final existing = _open[plyPath];
  if (existing != null) {
    existing.settingsJson = settings;
    final url = existing.page;
    await (launch ?? _launch)(url);
    return url;
  }
  final files = viewerFiles ?? await bundledViewerFiles();
  for (final name in ['index.html', 'index.css', 'index.js']) {
    if (!files.containsKey(name)) {
      throw Exception('The splat viewer is missing');
    }
  }
  final server = await _SplatViewerServer.start(
    plyPath: plyPath,
    settingsJson: settings,
    files: files,
  );
  _open[plyPath] = server;
  final url = server.page;
  await (launch ?? _launch)(url);
  return url;
}

Future<Map<String, List<int>>> bundledViewerFiles() async {
  final cached = _bundled;
  if (cached != null) return cached;
  final files = <String, List<int>>{};
  for (final name in _viewerAssetNames) {
    final data = await rootBundle.load('assets/supersplat_viewer/$name');
    files[name] = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
  }
  _bundled = files;
  return files;
}

Future<void> closeSplatViewers() async {
  for (final server in _open.values) {
    await server.close();
  }
  _open.clear();
}

Future<void> _launch(Uri url) async {
  if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
    throw Exception('Could not open the splat viewer');
  }
}

class _SplatViewerServer {
  _SplatViewerServer._(
    this._server,
    this.plyPath,
    this.settingsJson,
    this._files,
  );

  final HttpServer _server;
  final String plyPath;
  String settingsJson;
  final Map<String, List<int>> _files;

  static Future<_SplatViewerServer> start({
    required String plyPath,
    required String settingsJson,
    required Map<String, List<int>> files,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final live = _SplatViewerServer._(server, plyPath, settingsJson, files);
    server.listen(live._handle);
    return live;
  }

  Uri get page {
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _server.port,
      path: '/viewer/index.html',
      queryParameters: const {
        'content': '/scene.ply',
        'settings': '/settings.json',
        'nofx': '',
        'noanim': '',
      },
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
      switch (request.uri.path) {
        case '/viewer/index.html':
          _sendBytes(response, _files['index.html'], _type('html'));
        case '/viewer/index.css':
          _sendBytes(response, _files['index.css'], _type('css'));
        case '/viewer/index.js':
          _sendBytes(response, _files['index.js'], _type('javascript'));
        case '/viewer/LICENSE':
          _sendBytes(response, _files['LICENSE'], _type('plain'));
        case '/settings.json':
          _sendBytes(response, utf8.encode(settingsJson), ContentType.json);
        case '/scene.ply':
          await _sendPly(response);
        default:
          response.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      response.statusCode = HttpStatus.internalServerError;
    } finally {
      await response.close();
    }
  }

  ContentType _type(String subtype) {
    final primary =
        subtype == 'plain' ||
            subtype == 'html' ||
            subtype == 'css' ||
            subtype == 'javascript'
        ? 'text'
        : 'application';
    return ContentType(primary, subtype, charset: 'utf-8');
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

  Future<void> _sendPly(HttpResponse response) async {
    final file = File(plyPath);
    if (!file.existsSync()) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    response.headers.contentType = ContentType.binary;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.contentLength = await file.length();
    await response.addStream(file.openRead());
  }
}
