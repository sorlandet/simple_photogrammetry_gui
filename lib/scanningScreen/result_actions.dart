import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hexcolor/hexcolor.dart';
import 'package:simple_photogrammetry_gui/utils/result_files.dart';
import 'package:simple_photogrammetry_gui/utils/splat_viewer.dart';

/// One program invocation for Show in Finder or Open.
class ResultAction {
  const ResultAction(this.executable, this.arguments);

  final String executable;
  final List<String> arguments;
}

String revealButtonLabel(String operatingSystem) {
  switch (operatingSystem) {
    case 'macos':
      return 'Show in Finder';
    case 'windows':
      return 'Show in Explorer';
    default:
      return 'Show in File Manager';
  }
}

/// Selects [filePath] in the platform's file manager.
ResultAction revealAction(String filePath, {required String operatingSystem}) {
  final absolute = File(filePath).absolute.path;
  switch (operatingSystem) {
    case 'macos':
      return ResultAction('open', ['-R', absolute]);
    case 'windows':
      return ResultAction('explorer', ['/select,$absolute']);
    default:
      final uri = Uri.file(absolute);
      return ResultAction('dbus-send', [
        '--session',
        '--dest=org.freedesktop.FileManager1',
        '--type=method_call',
        '/org/freedesktop/FileManager1',
        'org.freedesktop.FileManager1.ShowItems',
        'array:string:$uri',
        'string:',
      ]);
  }
}

/// Used on Linux when the file manager cannot select a file.
ResultAction? revealFallback(
  String filePath, {
  required String operatingSystem,
}) {
  if (operatingSystem == 'macos' || operatingSystem == 'windows') return null;
  return ResultAction('xdg-open', [File(filePath).absolute.parent.path]);
}

/// Opens [filePath] with the default application.
ResultAction openAction(String filePath, {required String operatingSystem}) {
  final absolute = File(filePath).absolute.path;
  switch (operatingSystem) {
    case 'macos':
      return ResultAction('open', [absolute]);
    case 'windows':
      return ResultAction('cmd', ['/c', 'start', '', absolute]);
    default:
      return ResultAction('xdg-open', [absolute]);
  }
}

Future<void> runResultAction(ResultAction action) async {
  final result = await Process.run(action.executable, action.arguments);
  // Explorer reports a failure even when it has selected the file.
  if (action.executable == 'explorer' || result.exitCode == 0) return;
  final error = result.stderr.toString().trim();
  throw Exception(
    error.isEmpty
        ? '${action.executable} exited with code ${result.exitCode}'
        : error,
  );
}

Future<void> revealResult(
  String filePath, {
  required String operatingSystem,
  Future<void> Function(ResultAction action)? run,
}) async {
  final launch = run ?? runResultAction;
  try {
    await launch(revealAction(filePath, operatingSystem: operatingSystem));
  } catch (_) {
    final fallback = revealFallback(filePath, operatingSystem: operatingSystem);
    if (fallback == null) rethrow;
    await launch(fallback);
  }
}

/// Show in Finder, Open, and, for a mesh, Save as ZIP. Shown once a job is done.
class JobResultBar extends StatelessWidget {
  const JobResultBar({
    super.key,
    required this.outputFolder,
    required this.splat,
    required this.splatSteps,
    required this.operatingSystem,
    this.fileExists,
    this.run,
    this.saveZip,
    this.viewSplat,
    this.onError,
  });

  final String outputFolder;
  final bool splat;
  final String splatSteps;
  final String operatingSystem;
  final bool Function(String path)? fileExists;
  final Future<void> Function(ResultAction action)? run;
  final Future<void> Function(String objPath)? saveZip;
  final Future<void> Function(String plyPath)? viewSplat;
  final void Function(Object error)? onError;

  @override
  Widget build(BuildContext context) {
    final result = jobResultPath(
      outputFolder: outputFolder,
      splat: splat,
      splatSteps: splatSteps,
    );
    final exists = fileExists ?? (path) => File(path).existsSync();
    if (result == null || !exists(result)) return const SizedBox.shrink();

    final cream = HexColor('#ebdbb2');
    final style = TextButton.styleFrom(foregroundColor: cream);

    Future<void> launch(ResultAction action) async {
      try {
        await (run ?? runResultAction)(action);
      } catch (error) {
        onError?.call(error);
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        children: [
          TextButton(
            onPressed: () async {
              try {
                await revealResult(
                  result,
                  operatingSystem: operatingSystem,
                  run: run,
                );
              } catch (error) {
                onError?.call(error);
              }
            },
            style: style,
            child: Text(revealButtonLabel(operatingSystem)),
          ),
          TextButton(
            onPressed: () =>
                launch(openAction(result, operatingSystem: operatingSystem)),
            style: style,
            child: const Text('Open'),
          ),
          if (splat)
            TextButton(
              onPressed: () async {
                try {
                  if (viewSplat != null) {
                    await viewSplat!(result);
                  } else {
                    await openSplatViewer(result);
                  }
                } catch (error) {
                  onError?.call(error);
                }
              },
              style: style,
              child: const Text('View'),
            ),
          if (!splat)
            TextButton(
              onPressed: () async {
                try {
                  if (saveZip != null) {
                    await saveZip!(result);
                  } else {
                    await saveTexturedMeshZip(result);
                  }
                } catch (error) {
                  onError?.call(error);
                }
              },
              style: style,
              child: const Text('Save as ZIP'),
            ),
        ],
      ),
    );
  }
}
