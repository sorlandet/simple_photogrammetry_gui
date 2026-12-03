import 'dart:io';

import 'package:path/path.dart' as path;

/// The folder under Documents that holds projects this app creates.
const projectsFolderName = 'Simple Photogrammetry';

final _illegalName = RegExp(r'[<>:"/\\|?*\x00-\x1f]');
final _trailingDots = RegExp(r'[. ]+$');
final _reservedName = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$',
  caseSensitive: false,
);

/// A project name typed by the user. Illegal characters are removed. An
/// empty result stays empty so the caller can ask again.
String projectNameFromText(String requested) {
  var name = requested.replaceAll(_illegalName, '');
  name = name.replaceAll(_trailingDots, '').trim();
  if (name.isEmpty || name == '.' || name == '..') return '';
  if (_reservedName.hasMatch(name)) return '${name}_';
  return name;
}

/// The project folder name for a photo folder. Illegal characters are
/// removed. An empty result becomes "Project".
String projectNameFromSource(String sourceFolder) {
  var name = path.basename(sourceFolder).replaceAll(_illegalName, '');
  name = name.replaceAll(_trailingDots, '').trim();
  if (name.isEmpty || name == '.' || name == '..') return 'Project';
  if (_reservedName.hasMatch(name)) return '${name}_';
  return name;
}

/// The first free project path under Documents. The first project keeps the
/// source name. The next ones are `name-2`, `name-3`, and so on.
String projectPathFor({
  required String documentsPath,
  required String sourceFolder,
  required bool Function(String path) exists,
}) {
  final parent = path.join(documentsPath, projectsFolderName);
  final base = projectNameFromSource(sourceFolder);
  for (var n = 1; n < 10000; n++) {
    final name = n == 1 ? base : '$base-$n';
    final candidate = path.join(parent, name);
    if (!exists(candidate)) return candidate;
  }
  throw StateError('No free project name for $base');
}

/// Creates the project directory and returns its path. It does not create
/// the pipeline's working files.
Future<String> createProjectDirectory(String projectPath) async {
  final directory = await Directory(projectPath).create(recursive: true);
  return directory.path;
}
