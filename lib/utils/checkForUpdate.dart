import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

/// The numbers and pre-release suffix of a tag such as "v1.2.3" or
/// "V1.1.5-beta"; null when the tag is not a version.
({List<int> numbers, String preRelease})? _parseVersion(String tag) {
  final match = RegExp(r'^[vV]?(\d+(?:\.\d+)*)(?:-([0-9A-Za-z.-]+))?$').firstMatch(tag.trim());
  if (match == null) return null;
  return (numbers: match[1]!.split('.').map(int.parse).toList(), preRelease: match[2] ?? '');
}

/// Whether [latest] is a later version than [current]. Missing parts count as
/// zero, so v1.2 equals v1.2.0, and a pre-release comes before its release.
/// Tags that are not versions are never newer.
bool isNewerRelease(String current, String latest) {
  final installed = _parseVersion(current);
  final published = _parseVersion(latest);
  if (installed == null || published == null) return false;

  for (var i = 0; i < max(installed.numbers.length, published.numbers.length); i++) {
    final a = i < installed.numbers.length ? installed.numbers[i] : 0;
    final b = i < published.numbers.length ? published.numbers[i] : 0;
    if (a != b) return b > a;
  }
  if (installed.preRelease == published.preRelease) return false;
  if (published.preRelease.isEmpty) return true;
  if (installed.preRelease.isEmpty) return false;
  return published.preRelease.compareTo(installed.preRelease) > 0;
}

/// Whether a release has a download for [os], a Platform.operatingSystem
/// value, judged by its file names. Upstream publishes AppImages and a
/// Windows zip, so there is nothing to offer on macOS.
bool hasDownloadFor(String os, Iterable<String> assetNames) {
  final names = assetNames.map((name) => name.toLowerCase());
  return switch (os) {
    'windows' => names.any((name) => name.contains('windows')),
    'linux' => names.any((name) => name.endsWith('.appimage')),
    'macos' => names.any((name) => name.endsWith('.dmg') || name.contains('macos')),
    _ => false,
  };
}

/// The tag to offer as an update, or null. [release] is the JSON GitHub
/// returns for a release.
String? updateToOffer(Map<String, dynamic> release, String currentTag, String os) {
  final tag = release['tag_name'];
  if (tag is! String || !isNewerRelease(currentTag, tag)) return null;
  final assets = release['assets'];
  final names = assets is List
      ? assets.map((asset) => asset is Map ? asset['name'] : null).whereType<String>()
      : const <String>[];
  return hasDownloadFor(os, names) ? tag : null;
}

Future<String?> checkForUpdates(String currentTag) async {
  final url = Uri.parse(
    'https://api.github.com/repos/edin45/simple_photogrammetry_gui/releases/latest',
  );

  try {
    final response = await http
        .get(url, headers: {'User-Agent': 'simple_photogrammetry_gui'})
        .timeout(const Duration(seconds: 5));

    if (response.statusCode == 200) {
      return updateToOffer(jsonDecode(response.body), currentTag, Platform.operatingSystem);
    } else {
      print('GitHub API returned status code: ${response.statusCode}');
    }
  } catch (e) {
    print('Failed to check for updates: $e');
  }

  return null;
}
