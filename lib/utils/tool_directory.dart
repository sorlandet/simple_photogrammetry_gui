import 'dart:io';

import 'package:path/path.dart' as path;

/// Points the app at a tools folder ahead of the app bundle and Application Support.
const executableDirectoryVariable =
    'SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY';

/// One place the app looks for its helper programs.
class ToolLocation {
  const ToolLocation(this.path, this.label);

  final String path;

  /// Short name shown in the missing-tools dialog, next to [path].
  final String label;
}

/// Folders the app looks in, first choice first.
///
/// On macOS that is a folder given by the caller, then
/// [executableDirectoryVariable], then `Contents/Resources/photogrammetry/bin`
/// inside the app, then `~/Library/Application Support/simple_photogrammetry_gui/bin`.
/// On Linux it is the given folder, then the variable, then `$APPDIR/usr/bin`,
/// then `/workspace/install/bin`.
List<ToolLocation> toolLocations({
  required bool macOS,
  String? configuredDirectory,
  Map<String, String> environment = const {},
  String? resolvedExecutable,
}) {
  final locations = <ToolLocation>[];
  void add(String? directory, String label) {
    if (directory == null || directory.isEmpty) return;
    locations.add(ToolLocation(directory, label));
  }

  add(configuredDirectory, 'given tools folder');
  add(environment[executableDirectoryVariable], executableDirectoryVariable);

  if (macOS) {
    add(bundleToolsDirectory(resolvedExecutable), 'app bundle');
    final home = environment['HOME'];
    add(
      home == null || home.isEmpty
          ? null
          : path.join(
              home,
              'Library',
              'Application Support',
              'simple_photogrammetry_gui',
              'bin',
            ),
      'Application Support',
    );
  } else {
    final appDir = environment['APPDIR'];
    add(
      appDir == null || appDir.isEmpty
          ? '/workspace/install/bin'
          : '$appDir/usr/bin',
      appDir == null || appDir.isEmpty ? 'install folder' : 'APPDIR',
    );
  }
  return locations;
}

/// `Contents/Resources/photogrammetry/bin` for an executable inside a Mac app.
/// Null when [resolvedExecutable] is not `Something.app/Contents/MacOS/<name>`.
String? bundleToolsDirectory(String? resolvedExecutable) {
  if (resolvedExecutable == null || resolvedExecutable.isEmpty) return null;
  final macOSDir = path.dirname(resolvedExecutable);
  if (path.basename(macOSDir) != 'MacOS') return null;
  final contents = path.dirname(macOSDir);
  if (path.basename(contents) != 'Contents') return null;
  return path.normalize(
    path.join(contents, 'Resources', 'photogrammetry', 'bin'),
  );
}

/// The first folder that contains every [requiredTools] entry.
/// With no required names, the first folder. When none is complete, the first
/// folder anyway, so the caller still has a path to report.
String selectToolDirectory(
  List<ToolLocation> locations, {
  List<String> requiredTools = const [],
  bool Function(String path)? exists,
}) {
  if (locations.isEmpty) {
    throw ArgumentError('no tool locations');
  }
  if (requiredTools.isEmpty || exists == null) return locations.first.path;
  for (final location in locations) {
    final complete = requiredTools.every(
      (tool) => exists(path.join(location.path, tool)),
    );
    if (complete) return location.path;
  }
  return locations.first.path;
}

/// True for a file, a directory, or a link to one. A broken link is absent.
bool pathExists(String filePath) =>
    FileSystemEntity.typeSync(filePath) != FileSystemEntityType.notFound;

/// What the missing-tools dialog shows: every folder, and what it lacked.
String describeMissingTools({
  required List<ToolLocation> locations,
  required List<String> tools,
  required bool Function(String path) exists,
}) {
  final lines = <String>['Looked in:'];
  for (final location in locations) {
    if (!exists(location.path)) {
      lines.add('${location.path} (${location.label}): folder not found');
      continue;
    }
    final missing = [
      for (final tool in tools)
        if (!exists(path.join(location.path, tool))) tool,
    ];
    lines.add(
      missing.isEmpty
          ? '${location.path} (${location.label})'
          : '${location.path} (${location.label}): missing ${missing.join(', ')}',
    );
  }
  lines.add('');
  lines.add('Build them with: bash macos_compilation_scripts/build_tools.sh');
  return lines.join('\n');
}
