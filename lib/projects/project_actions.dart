import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/new_project.dart';

/// The photo folder for a project that has not started. This is not the job
/// file, so a not-started project does not offer Resume.
const sourceFileName = 'source.json';

class ProjectNameTaken implements Exception {
  ProjectNameTaken(this.name);
  final String name;
}

class ProjectDeleteRefused implements Exception {
  const ProjectDeleteRefused();
}

String? readSourceFolder(String projectPath) {
  final file = File(path.join(projectPath, sourceFileName));
  if (!file.existsSync()) return null;
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map) return null;
    final images = decoded['images'];
    if (images is String && images.isNotEmpty) return images;
  } catch (_) {
    return null;
  }
  return null;
}

/// Writes the photo folder by renaming a finished temporary file over it.
Future<void> writeSourceFolder(String projectPath, String images) async {
  final target = File(path.join(projectPath, sourceFileName));
  final partial = File('${target.path}.partial');
  await partial.writeAsString(jsonEncode({'images': images}), flush: true);
  await partial.rename(target.path);
}

/// The path [projectPath] would have under [requestedName]. The current name
/// is left as it is. A different name that already exists is refused.
String renamedProjectPath({
  required String projectPath,
  required String requestedName,
  required bool Function(String path) exists,
}) {
  final name = projectNameFromSource(requestedName);
  final destination = path.join(path.dirname(projectPath), name);
  if (path.normalize(destination) == path.normalize(projectPath)) {
    return projectPath;
  }
  if (exists(destination)) throw ProjectNameTaken(name);
  return destination;
}

bool _protectsPhotos(String projectPath, String? photoFolder) {
  if (photoFolder == null || photoFolder.isEmpty) return false;
  final project = path.normalize(projectPath);
  final photos = path.normalize(photoFolder);
  return project == photos ||
      path.isWithin(project, photos) ||
      path.isWithin(photos, project);
}

/// Deletes the project directory. The photo folder is left in place.
Future<void> deleteProjectDirectory(
  String projectPath, {
  String? photoFolder,
}) async {
  if (_protectsPhotos(projectPath, photoFolder)) {
    throw const ProjectDeleteRefused();
  }
  final directory = Directory(projectPath);
  if (await directory.exists()) await directory.delete(recursive: true);
}
