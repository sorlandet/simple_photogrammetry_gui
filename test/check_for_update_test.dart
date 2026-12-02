import 'package:flutter_test/flutter_test.dart';
import 'package:simple_photogrammetry_gui/utils/checkForUpdate.dart';

// Asset names from upstream's v1.1.6 release.
const _upstreamAssets = [
  {'name': 'BETA.simple_photogrammetry_gui-x86_64_AMD_v1.1.6.AppImage'},
  {'name': 'simple_photogrammetry_gui-x86_64_CPU_Only_v1.1.6.AppImage'},
  {'name': 'simple_photogrammetry_gui_v1.1.6_Windows.zip'},
];

void main() {
  test('isNewerRelease compares numbers, not text', () {
    expect(isNewerRelease('v1.1.6', 'V1.1.5'), isFalse);
    expect(isNewerRelease('v1.1.6', 'v1.1.6'), isFalse);
    expect(isNewerRelease('v1.1.6', 'V1.1.6'), isFalse);
    expect(isNewerRelease('v1.1.6', 'v1.1.10'), isTrue);
    expect(isNewerRelease('v1.1.6', 'v1.2'), isTrue);
    expect(isNewerRelease('v1.2', 'v1.2.0'), isFalse);
    expect(isNewerRelease('v1.1.6', 'v2.0.0'), isTrue);
  });

  test('a pre-release comes before its release', () {
    expect(isNewerRelease('v1.2.0-beta', 'v1.2.0'), isTrue);
    expect(isNewerRelease('v1.2.0', 'v1.2.0-beta'), isFalse);
    expect(isNewerRelease('v1.1.6', 'v1.2.0-beta'), isTrue);
  });

  test('tags that are not versions are never newer', () {
    expect(isNewerRelease('v1.1.6', 'nightly'), isFalse);
    expect(isNewerRelease('dev', 'v9.0.0'), isFalse);
  });

  test('updateToOffer needs a newer release with a download for this system', () {
    final release = {'tag_name': 'v1.2.0', 'assets': _upstreamAssets};
    expect(updateToOffer(release, 'v1.1.6', 'windows'), 'v1.2.0');
    expect(updateToOffer(release, 'v1.1.6', 'linux'), 'v1.2.0');
    expect(updateToOffer(release, 'v1.1.6', 'macos'), isNull);
    expect(updateToOffer({'tag_name': 'V1.1.5', 'assets': _upstreamAssets}, 'v1.1.6', 'windows'), isNull);
  });

  test('updateToOffer accepts a macOS download when there is one', () {
    final release = {
      'tag_name': 'v1.2.0',
      'assets': [
        {'name': 'simple_photogrammetry_gui_v1.2.0.dmg'},
      ],
    };
    expect(updateToOffer(release, 'v1.1.6', 'macos'), 'v1.2.0');
  });

  test('updateToOffer ignores a malformed release', () {
    expect(updateToOffer({}, 'v1.1.6', 'windows'), isNull);
    expect(updateToOffer({'tag_name': 'v1.2.0'}, 'v1.1.6', 'windows'), isNull);
  });
}
