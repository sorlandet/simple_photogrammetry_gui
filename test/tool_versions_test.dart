import 'package:flutter_test/flutter_test.dart';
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
}
