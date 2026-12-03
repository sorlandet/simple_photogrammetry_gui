import 'package:shared_preferences/shared_preferences.dart';

/// Output folders the window lists, most recently opened first.
const projectFoldersKey = 'project_folders';

// Keep each reload and any resulting write together when actions overlap.
Future<void> _projectFolderOperations = Future<void>.value();

Future<List<String>> _accessProjectFolders([
  List<String> Function(List<String>)? update,
]) {
  final operation = _projectFolderOperations.then((_) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final current = prefs.getStringList(projectFoldersKey) ?? const <String>[];
    if (update == null) return current;
    final next = update(current);
    await prefs.setStringList(projectFoldersKey, next);
    return next;
  });
  _projectFolderOperations = operation.then<void>(
    (_) {},
    onError: (Object _, StackTrace _) {},
  );
  return operation;
}

Future<List<String>> loadProjectFolders() => _accessProjectFolders();

/// Remembers [folder] at the top of the list. Opening the same folder again
/// moves it to the top and does not add a second row.
Future<List<String>> rememberProjectFolder(String folder) =>
    _accessProjectFolders(
      (current) => [folder, ...current.where((path) => path != folder)],
    );

/// Drops [folder] from the list. The directory is left on disk.
Future<List<String>> forgetProjectFolder(String folder) =>
    _accessProjectFolders(
      (current) => current.where((path) => path != folder).toList(),
    );

/// Replaces [from] with [to] and keeps the row's place. One path is listed
/// once.
Future<List<String>> replaceProjectFolder(String from, String to) =>
    _accessProjectFolders((current) {
      final next = <String>[];
      var found = false;
      for (final folder in current) {
        final updated = folder == from ? to : folder;
        if (folder == from) found = true;
        if (next.contains(updated)) continue;
        next.add(updated);
      }
      if (!found) next.insert(0, to);
      return next;
    });
