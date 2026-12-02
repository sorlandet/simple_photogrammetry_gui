import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as path;

/// True for "Done" and for "Done · 18 min".
bool jobIsDone(String status) =>
    status == 'Done' || status.startsWith('Done ·');

/// The file the done actions act on. A splat is `export_<steps>.ply`.
String? jobResultPath({
  required String outputFolder,
  required bool splat,
  required String splatSteps,
}) {
  if (outputFolder.isEmpty) return null;
  if (splat) {
    if (splatSteps.isEmpty) return null;
    return path.join(outputFolder, 'export_$splatSteps.ply');
  }
  return path.join(outputFolder, 'textured.obj');
}

/// `mtllib` names from an OBJ, in order.
List<String> mtllibNames(String objText) {
  final names = <String>[];
  for (final raw in objText.split('\n')) {
    final line = raw.trim();
    if (!line.toLowerCase().startsWith('mtllib ')) continue;
    names.addAll(
      line.substring(7).split(RegExp(r'\s+')).where((name) => name.isNotEmpty),
    );
  }
  return names;
}

const _textureWords = {
  'map_ka',
  'map_kd',
  'map_ks',
  'map_ns',
  'map_d',
  'map_bump',
  'bump',
  'disp',
  'decal',
  'refl',
  'map_refl',
  'norm',
};

/// Texture file names from an MTL. The file name is the last word on the line,
/// so `map_Kd -s 1 1 1 tile.png` still yields `tile.png`.
List<String> textureNames(String mtlText) {
  final names = <String>[];
  for (final raw in mtlText.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length < 2 ||
        !_textureWords.contains(parts.first.toLowerCase())) {
      continue;
    }
    names.add(parts.last);
  }
  return names;
}

/// The OBJ, each MTL it names, and every texture those materials reference.
/// Names are the paths written in the files, relative to the OBJ.
List<String> texturedMeshEntries({
  required String objName,
  required String objText,
  required Map<String, String> materials,
}) {
  final names = <String>[objName];
  final seen = {objName};
  void add(String name) {
    if (name.isEmpty || !seen.add(name)) return;
    names.add(name);
  }

  for (final material in mtllibNames(objText)) {
    add(material);
    final text = materials[material];
    if (text == null) continue;
    for (final texture in textureNames(text)) {
      add(texture);
    }
  }
  return names;
}

/// Writes `textured_mesh.zip` next to [objPath]. The zip holds the OBJ, its
/// MTL and the textures that MTL names, and nothing else in the folder.
String writeTexturedMeshZip(String objPath) {
  final directory = path.dirname(objPath);
  final objFile = File(objPath);
  if (!objFile.existsSync()) {
    throw FileSystemException('The result is missing', objPath);
  }
  final objText = objFile.readAsStringSync();
  final materials = <String, String>{};
  for (final name in mtllibNames(objText)) {
    final file = File(path.join(directory, name));
    if (!file.existsSync()) {
      throw FileSystemException('The material file is missing', file.path);
    }
    materials[name] = file.readAsStringSync();
  }
  final entries = texturedMeshEntries(
    objName: path.basename(objPath),
    objText: objText,
    materials: materials,
  );
  for (final name in entries) {
    final file = File(path.join(directory, name));
    if (!file.existsSync()) {
      throw FileSystemException('A texture is missing', file.path);
    }
  }

  final zipPath = path.join(directory, 'textured_mesh.zip');
  final partial = '$zipPath.partial';
  final encoder = ZipFileEncoder();
  encoder.create(partial);
  try {
    for (final name in entries) {
      encoder.addFileSync(File(path.join(directory, name)), name);
    }
    encoder.closeSync();
  } catch (_) {
    final leftover = File(partial);
    if (leftover.existsSync()) leftover.deleteSync();
    rethrow;
  }
  final destination = File(zipPath);
  if (destination.existsSync()) destination.deleteSync();
  File(partial).renameSync(zipPath);
  return zipPath;
}

/// Packs the mesh off the UI isolate. Returns the zip's path.
Future<String> saveTexturedMeshZip(String objPath) {
  return Isolate.run(() => writeTexturedMeshZip(objPath));
}
