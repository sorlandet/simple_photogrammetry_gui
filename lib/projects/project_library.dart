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
