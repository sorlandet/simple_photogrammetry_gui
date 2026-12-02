import 'dart:io';

import 'package:path/path.dart' as path;

// Versions the helper programs report about themselves, shown in the About
// window. Only COLMAP, OpenMVS and Brush print one.

/// "4.2.1 (CPU build)" from "COLMAP 4.2.1 (Commit ... without GPU support, ...)".
String? parseColmapVersion(String output) {
  final match = RegExp(r'COLMAP (\d+\.\d+(?:\.\d+)?)').firstMatch(output);
  if (match == null) return null;
  return output.contains('without GPU support') ? "${match[1]} (CPU build)" : match[1];
}

/// "2.4.0 (8dad1e7)" from "OpenMVS x64 v2.4.0 (8dad1e7)".
String? parseOpenMvsVersion(String output) {
  final match = RegExp(r'OpenMVS \S+ v(\d+\.\d+(?:\.\d+)?)(?: \(([0-9a-f]+)\))?').firstMatch(output);
  if (match == null) return null;
  return match[2] == null ? match[1] : "${match[1]} (${match[2]})";
}

/// "0.3.0" from "brush-cli 0.3.0".
String? parseBrushVersion(String output) =>
    RegExp(r'brush-cli (\d+\.\d+(?:\.\d+)?)').firstMatch(output)?[1];

/// Runs the helper programs in [toolDirectory] and returns the versions found,
/// keyed by tool name. A program that is missing or fails is left out.
Future<Map<String, String>> detectToolVersions(String toolDirectory) async {
  // OpenMVS writes a log file into its working folder on every start, --help
  // included, so the programs run in a folder that is deleted afterwards.
  final workingFolder = await Directory.systemTemp.createTemp('spg-versions-');

  Future<String?> version(String program, List<String> arguments, String? Function(String) parse) async {
    try {
      final result = await Process.run(
        path.join(toolDirectory, program),
        arguments,
        workingDirectory: workingFolder.path,
      ).timeout(const Duration(seconds: 10));
      return parse("${result.stdout}${result.stderr}");
    } catch (_) {
      return null;
    }
  }

  final found = await Future.wait([
    version('colmap', ['-h'], parseColmapVersion),
    version(path.join('OpenMVS', 'InterfaceCOLMAP'), ['--help'], parseOpenMvsVersion),
    version(path.join('brush', 'brush_app'), ['--version'], parseBrushVersion),
  ]);
  try {
    await workingFolder.delete(recursive: true);
  } catch (_) {
    // A program that timed out may still hold a file open; the system cleans its temporary folder.
  }
  return {
    if (found[0] != null) 'COLMAP': found[0]!,
    if (found[1] != null) 'OpenMVS': found[1]!,
    if (found[2] != null) 'Brush': found[2]!,
  };
}
