import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:simple_photogrammetry_gui/utils/scene_viewer.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The mesh preview in the active tab. macOS embeds it in a web view.
/// Other systems open the same page in the browser.
class SceneView extends StatefulWidget {
  const SceneView({super.key, required this.outputPath, required this.textured})
    : dense = false,
      tsdf = false,
      advancingFront = false,
      rimMesh = null,
      sparseImages = null;

  const SceneView.dense({super.key, required this.outputPath})
    : dense = true,
      tsdf = false,
      advancingFront = false,
      rimMesh = null,
      textured = false,
      sparseImages = null;

  const SceneView.tsdf({super.key, required this.outputPath})
    : dense = false,
      tsdf = true,
      advancingFront = false,
      rimMesh = null,
      textured = false,
      sparseImages = null;

  const SceneView.tsdfComparison({
    super.key,
    required this.outputPath,
    required File mesh,
  }) : dense = false,
       tsdf = true,
       advancingFront = false,
       rimMesh = mesh,
       textured = false,
       sparseImages = null;

  const SceneView.advancingFront({super.key, required this.outputPath})
    : dense = false,
      tsdf = false,
      advancingFront = true,
      rimMesh = null,
      textured = false,
      sparseImages = null;

  const SceneView.rimProfile({
    super.key,
    required this.outputPath,
    required File mesh,
  }) : dense = false,
       tsdf = false,
       advancingFront = false,
       textured = false,
       rimMesh = mesh,
       sparseImages = null;

  const SceneView.colmap({
    super.key,
    required this.outputPath,
    required File images,
  }) : dense = false,
       tsdf = false,
       advancingFront = false,
       rimMesh = null,
       sparseImages = images,
       textured = false;

  final String outputPath;
  final bool textured;
  final bool dense;
  final bool tsdf;
  final bool advancingFront;
  final File? rimMesh;
  final File? sparseImages;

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
      final server = switch (widget.sparseImages) {
        final File images => await startSparseViewer(widget.outputPath, images),
        null when widget.dense => await startDenseViewer(widget.outputPath),
        null => await startSceneViewer(
          widget.outputPath,
          textured: widget.textured,
          tsdf: widget.tsdf,
          advancingFront: widget.advancingFront,
          rimMesh: widget.rimMesh,
        ),
      };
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

  KeyEventResult _denseKeys(WebViewController controller, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => 'ArrowLeft',
      LogicalKeyboardKey.arrowRight => 'ArrowRight',
      _ => null,
    };
    if (key == null) return KeyEventResult.ignored;
    // Native WebView focus handles keys in the page itself. Handle them here
    // as well while Flutter owns focus, for example just after selecting Dense.
    unawaited(
      controller
          .runJavaScript("window.denseStep?.('$key')")
          .catchError(
            (Object error) => debugPrint('Dense navigation failed: $error'),
          ),
    );
    return KeyEventResult.handled;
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
      final preview = WebViewWidget(controller: controller);
      if (!widget.dense) return preview;
      return Focus(
        autofocus: true,
        onKeyEvent: (_, event) => _denseKeys(controller, event),
        child: preview,
      );
    }
    return Center(
      child: Text(
        _message ?? 'Loading preview…',
        style: TextStyle(color: HexColor('#ebdbb2'), fontSize: 16),
      ),
    );
  }
}
