import 'package:shared_preferences/shared_preferences.dart';

/// Output folders the window lists, most recently opened first.
const projectFoldersKey = 'project_folders';

Future<List<String>> loadProjectFolders() async {
  final prefs = await SharedPreferences.getInstance();
  return List<String>.from(prefs.getStringList(projectFoldersKey) ?? const []);
}

/// Remembers [folder] at the top of the list. Opening the same folder again
/// moves it to the top and does not add a second row.
Future<List<String>> rememberProjectFolder(String folder) async {
  final prefs = await SharedPreferences.getInstance();
  final current = prefs.getStringList(projectFoldersKey) ?? const [];
  final next = [folder, ...current.where((path) => path != folder)];
  await prefs.setStringList(projectFoldersKey, next);
  return next;
}

/// Drops [folder] from the list. The directory is left on disk.
Future<List<String>> forgetProjectFolder(String folder) async {
  final prefs = await SharedPreferences.getInstance();
  final current = prefs.getStringList(projectFoldersKey) ?? const [];
  final next = current.where((path) => path != folder).toList();
  await prefs.setStringList(projectFoldersKey, next);
  return next;
}

/// Replaces [from] with [to] and keeps the row's place. One path is listed
/// once.
Future<List<String>> replaceProjectFolder(String from, String to) async {
  final prefs = await SharedPreferences.getInstance();
  final current = List<String>.from(
    prefs.getStringList(projectFoldersKey) ?? const [],
  );
  final next = <String>[];
  var found = false;
  for (final folder in current) {
    final updated = folder == from ? to : folder;
    if (folder == from) found = true;
    if (next.contains(updated)) continue;
    next.add(updated);
  }
  if (!found) next.insert(0, to);
  await prefs.setStringList(projectFoldersKey, next);
  return next;
}
