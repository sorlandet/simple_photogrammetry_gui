import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The mesh preview in the active tab. macOS embeds it in a web view.
/// Other systems open the same page in the browser.
class SceneView extends StatefulWidget {
  const SceneView({
    super.key,
    required this.outputPath,
    required this.textured,
  });

  final String outputPath;
  final bool textured;

  @override
  State<SceneView> createState() => _SceneViewState();
}

class _SceneViewState extends State<SceneView> {
  SceneServer? _server;
  WebViewController? _controller;
  String? _message;
  var _closed = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final server = await startSceneViewer(
        widget.outputPath,
        textured: widget.textured,
      );
      if (!mounted || _closed) {
        await server.close();
        return;
      }
      _server = server;
      if (!Platform.isMacOS) {
        final opened = await launchUrl(
          server.page,
          mode: LaunchMode.externalApplication,
        );
        if (!mounted || _closed) return;
        setState(() {
          _message = opened
              ? 'The preview opened in the browser.'
              : 'The preview could not be opened.';
        });
        return;
      }
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!mounted || _closed) return;
      await controller.loadRequest(server.page);
      if (!mounted || _closed) return;
      setState(() => _controller = controller);
    } catch (error, stack) {
      debugPrint('Scene view failed: $error\n$stack');
      if (!mounted || _closed) return;
      setState(() => _message = 'The preview could not be opened.');
    }
  }

  @override
  void dispose() {
    _closed = true;
    final server = _server;
    if (server != null) {
      server.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller != null) {
      return WebViewWidget(controller: controller);
    }
    return Center(
      child: Text(
        _message ?? 'Loading preview…',
        style: TextStyle(color: HexColor('#ebdbb2'), fontSize: 16),
      ),
    );
  }
}
