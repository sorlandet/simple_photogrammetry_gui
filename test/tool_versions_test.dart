import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/about/tool_versions.dart';

// Output captured from the tools that build_tools.sh installs on macOS.
void main() {
  test('parseColmapVersion marks a build without GPU support', () {
    expect(
      parseColmapVersion("COLMAP 4.2.1 (Commit Unknown on Unknown without GPU support, std hash maps)"),
      "4.2.1 (CPU build)",
    );
    expect(parseColmapVersion("COLMAP 4.0.4 (Commit 1a2b3c on 2025-08-01 with CUDA)"), "4.0.4");
    expect(parseColmapVersion("usage: something else"), isNull);
  });

  test('parseOpenMvsVersion keeps the commit', () {
    expect(parseOpenMvsVersion("12:04:01 [App     ] OpenMVS x64 v2.4.0 (8dad1e7)"), "2.4.0 (8dad1e7)");
    expect(parseOpenMvsVersion("OpenMVS x64 v2.3.0"), "2.3.0");
    expect(parseOpenMvsVersion("no banner"), isNull);
  });

  test('parseBrushVersion', () {
    expect(parseBrushVersion("brush-cli 0.3.0\n"), "0.3.0");
    expect(parseBrushVersion("error"), isNull);
  });

  test('detectToolVersions leaves no files behind', () async {
    final tools = await Directory.systemTemp.createTemp('spg-tools-');
    addTearDown(() => tools.delete(recursive: true));
    // Like OpenMVS, every fake program writes a log into its working folder.
    final marker = 'probe-${DateTime.now().microsecondsSinceEpoch}.log';
    Future<void> fake(String program, String output) async {
      final file = File(path.join(tools.path, program));
      await file.parent.create(recursive: true);
      await file.writeAsString('#!/bin/sh\ntouch $marker\necho "$output"\n');
      await Process.run('chmod', ['+x', file.path]);
    }

    await fake('colmap', 'COLMAP 4.2.1 (Commit Unknown on Unknown without GPU support)');
    await fake(path.join('OpenMVS', 'InterfaceCOLMAP'), 'OpenMVS x64 v2.4.0 (8dad1e7)');
    await fake(path.join('brush', 'brush_app'), 'brush-cli 0.3.0');

    final versions = await detectToolVersions(tools.path);

    expect(versions, {'COLMAP': '4.2.1 (CPU build)', 'OpenMVS': '2.4.0 (8dad1e7)', 'Brush': '0.3.0'});
    expect(File(marker).existsSync(), isFalse, reason: 'written into the current folder');
    final leftovers = Directory.systemTemp
        .listSync()
        .whereType<Directory>()
        .where((folder) => File(path.join(folder.path, marker)).existsSync());
    expect(leftovers, isEmpty, reason: 'the working folder was not deleted');
  }, skip: Platform.isWindows ? 'uses POSIX shell scripts' : false);
}
