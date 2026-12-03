import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/tool_directory.dart';

const _tools = ['colmap', 'OpenMVS/InterfaceCOLMAP'];

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('spg-tools-');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  String at(String name) => path.join(root.path, name);

  test('the macOS tool installer copies both turntable scripts', () async {
    final repo = Directory.current.path;
    final commands = Directory(at('commands'))..createSync();
    final tools = at('Installed tools');
    final stubs = {
      'sysctl': 'printf "1\\n"',
      'brew': 'exit 74',
      'mkdir': r'''
shift
for directory in "$@"; do
  case "$directory" in
    "$SPG_TEST_ROOT"/*) ;;
    *) exit 73 ;;
  esac
done
exec /bin/mkdir -p "$@"
''',
    };
    for (final entry in stubs.entries) {
      final command = File(path.join(commands.path, entry.key));
      await command.writeAsString('#!/bin/sh\n${entry.value}\n');
      expect((await Process.run('chmod', ['+x', command.path])).exitCode, 0);
    }

    final result = await Process.run(
      '/bin/bash',
      [path.join(repo, 'macos_compilation_scripts', 'build_tools.sh')],
      workingDirectory: root.path,
      environment: {
        'SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY': tools,
        'WORK_DIR': at('build'),
        'SPG_TEST_ROOT': root.path,
        'PATH': '${commands.path}:/usr/bin:/bin',
      },
    );

    // Stop before downloading or building native tools.
    expect(result.exitCode, 74, reason: '${result.stdout}\n${result.stderr}');
    for (final script in ['turntable_masks.py', 'turntable_poses.py']) {
      expect(
        File(path.join(tools, script)).readAsBytesSync(),
        File(path.join(repo, 'python', script)).readAsBytesSync(),
      );
    }
  }, skip: !Platform.isMacOS);

  void plant(String directory, {List<String> tools = _tools}) {
    for (final tool in tools) {
      final file = File(path.join(directory, tool));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('tool');
    }
  }

  String executableInBundle() => path.join(
    root.path,
    'Simple Photogrammetry.app',
    'Contents',
    'MacOS',
    'simple_photogrammetry_gui',
  );

  String bundleBin() => path.join(
    root.path,
    'Simple Photogrammetry.app',
    'Contents',
    'Resources',
    'photogrammetry',
    'bin',
  );

  String supportBin() => path.join(
    root.path,
    'home',
    'Library',
    'Application Support',
    'simple_photogrammetry_gui',
    'bin',
  );

  List<ToolLocation> macLocations({
    String? configured,
    String? environmentDirectory,
    String? resolvedExecutable,
  }) {
    return toolLocations(
      macOS: true,
      configuredDirectory: configured,
      resolvedExecutable: resolvedExecutable ?? executableInBundle(),
      environment: {
        'HOME': path.join(root.path, 'home'),
        if (environmentDirectory != null)
          executableDirectoryVariable: environmentDirectory,
      },
    );
  }

  test('bundle tools sit in Contents/Resources/photogrammetry/bin', () {
    expect(bundleToolsDirectory(executableInBundle()), bundleBin());
    expect(bundleToolsDirectory('/usr/bin/flutter'), isNull);
    expect(bundleToolsDirectory(null), isNull);
  });

  test(
    'the environment variable wins over the bundle and Application Support',
    () {
      final env = at('env-bin');
      plant(env);
      plant(bundleBin());
      plant(supportBin());

      expect(
        selectToolDirectory(
          macLocations(environmentDirectory: env),
          requiredTools: _tools,
          exists: pathExists,
        ),
        env,
      );
    },
  );

  test('a given folder wins over the environment variable', () {
    final given = at('given');
    final env = at('env-bin');
    plant(given);
    plant(env);

    expect(
      selectToolDirectory(
        macLocations(configured: given, environmentDirectory: env),
        requiredTools: _tools,
        exists: pathExists,
      ),
      given,
    );
  });

  test('the bundle wins when it is the first complete folder', () {
    plant(bundleBin());
    plant(supportBin());

    expect(
      selectToolDirectory(
        macLocations(),
        requiredTools: _tools,
        exists: pathExists,
      ),
      bundleBin(),
    );
  });

  test('an incomplete earlier folder does not hide a complete later one', () {
    plant(at('env-bin'), tools: ['colmap']);
    plant(bundleBin());

    expect(
      selectToolDirectory(
        macLocations(environmentDirectory: at('env-bin')),
        requiredTools: _tools,
        exists: pathExists,
      ),
      bundleBin(),
    );
  });

  test('Application Support is used when nothing earlier is complete', () {
    plant(supportBin());

    expect(
      selectToolDirectory(
        macLocations(environmentDirectory: at('missing-env')),
        requiredTools: _tools,
        exists: pathExists,
      ),
      supportBin(),
    );
  });

  test('a link to a tool counts as present', () {
    plant(supportBin());
    final linked = at('linked');
    Directory(linked).createSync();
    for (final tool in _tools) {
      final link = Link(path.join(linked, tool));
      link.parent.createSync(recursive: true);
      link.createSync(path.join(supportBin(), tool));
    }

    expect(
      selectToolDirectory(
        macLocations(environmentDirectory: linked),
        requiredTools: _tools,
        exists: pathExists,
      ),
      linked,
    );
  });

  test('when nothing is complete the report names every folder', () {
    plant(supportBin(), tools: ['colmap']);

    final locations = macLocations(environmentDirectory: at('env-bin'));
    final report = describeMissingTools(
      locations: locations,
      tools: _tools,
      exists: pathExists,
    );

    expect(report, contains(at('env-bin')));
    expect(report, contains('SIMPLE_PHOTOGRAMMETRY_EXECUTABLE_DIRECTORY'));
    expect(report, contains('folder not found'));
    expect(report, contains(bundleBin()));
    expect(report, contains('app bundle'));
    expect(report, contains(supportBin()));
    expect(report, contains('Application Support'));
    expect(report, contains('missing OpenMVS/InterfaceCOLMAP'));
    expect(report, contains('macos_compilation_scripts/build_tools.sh'));
    expect(
      selectToolDirectory(locations, requiredTools: _tools, exists: pathExists),
      at('env-bin'),
    );
  });

  test('Linux keeps APPDIR, and the variable comes before it', () {
    expect(
      toolLocations(
        macOS: false,
        environment: {'APPDIR': '/tmp/App.AppImage'},
      ).map((location) => location.path),
      ['/tmp/App.AppImage/usr/bin'],
    );
    expect(
      toolLocations(
        macOS: false,
        environment: {
          'APPDIR': '/tmp/App.AppImage',
          executableDirectoryVariable: '/opt/tools',
        },
      ).map((location) => location.path),
      ['/opt/tools', '/tmp/App.AppImage/usr/bin'],
    );
    expect(toolLocations(macOS: false).single.path, '/workspace/install/bin');
  });
}
