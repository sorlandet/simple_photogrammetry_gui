import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/projects/new_project.dart';
import 'package:simple_photogrammetry_gui/utils/copyImageFolder.dart';
import 'package:simple_photogrammetry_gui/utils/job_resume.dart';

/// The photo folder for a project that has not started. This is not the job
/// file, so a not-started project does not offer Resume.
const sourceFileName = 'source.json';

/// The name and description of a project. This is not the job file.
const projectFileName = 'project.json';

/// Photos copied into a project live here. The folder they were copied from
/// stays where it is.
const importedImagesFolderName = 'images';

String importedImagesPath(String projectPath) =>
    path.join(projectPath, importedImagesFolderName);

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
  await _writeJson(path.join(projectPath, sourceFileName), {'images': images});
}

String readProjectDescription(String projectPath) {
  final decoded = _readJson(path.join(projectPath, projectFileName));
  final description = decoded?['description'];
  if (description is String) return description;
  return '';
}

Future<void> writeProjectDescription(
  String projectPath,
  String description,
) async {
  await _writeJson(path.join(projectPath, projectFileName), {
    'description': description,
  });
}

/// Copies the photos from [sourceFolder] into the project. Files that are
/// not photos are left behind. Returns how many photos are in the project
/// afterwards. An empty source does not replace photos already imported.
Future<int> importImagesIntoProject(
  String sourceFolder,
  String projectPath,
) async {
  final photos = photoNamesIn(sourceFolder);
  if (photos.isEmpty) return 0;
  final destination = Directory(importedImagesPath(projectPath));
  if (path.normalize(destination.path) == path.normalize(sourceFolder)) {
    return photos.length;
  }
  if (await destination.exists()) {
    await for (final entity in destination.list()) {
      await entity.delete(recursive: true);
    }
  } else {
    await destination.create(recursive: true);
  }
  await copyImageFolder(sourceFolder, destination.path, () => false);
  return photoNamesIn(destination.path).length;
}

Future<void> _writeJson(String targetPath, Map<String, Object> value) async {
  final partial = File('$targetPath.partial');
  await partial.writeAsString(jsonEncode(value), flush: true);
  await partial.rename(targetPath);
}

Map<String, Object?>? _readJson(String targetPath) {
  final file = File(targetPath);
  if (!file.existsSync()) return null;
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is Map) return Map<String, Object?>.from(decoded);
  } catch (_) {
    return null;
  }
  return null;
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
  final photos = path.normalize(photoFolder);
  // Imported copies live inside the project and go with it.
  if (photos == path.normalize(importedImagesPath(projectPath))) return false;
  final project = path.normalize(projectPath);
  return project == photos ||
      path.isWithin(project, photos) ||
      path.isWithin(photos, project);
}

/// Deletes the project directory, including photos imported into it. A photo
/// folder outside the project is left in place.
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
