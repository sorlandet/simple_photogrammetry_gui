import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/scanningScreenModel.dart';
import 'package:simple_photogrammetry_gui/scanningScreen/scanningScreenView.dart';
import 'package:simple_photogrammetry_gui/settings/app_settings.dart';
import 'package:simple_photogrammetry_gui/utils/gpu_type.dart';
import 'package:window_manager/window_manager.dart';

// Pipeline settings; loadSettings() replaces these with the saved values.
String global_max_cpu_threads = Defaults.maxCpuThreads;
String splat_training_steps = Defaults.splatTrainingSteps;
String feature_matching_type = Defaults.featureMatchingType;
String sequential_matcher_overlap = Defaults.sequentialMatcherOverlap;
String gpu_cpu_type = resolveGpuType(Platform.environment);
String poissonExtraFlags = Defaults.poissonExtraFlags;
String surfaceTrimmerExtraFlags = Defaults.surfaceTrimmerExtraFlags;
String decimationArgs = "-t 1";
String meshingExtraFlags = Defaults.meshingExtraFlags;
String meshing_type = Defaults.meshingType;
String currentVersionTag = "v1.1.6";

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  WindowOptions windowOptions = const WindowOptions(
    size: Size(1200, 800),
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,
  );

  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  if (Platform.isWindows) {
    final SharedPreferences prefs = await SharedPreferences.getInstance();

    gpu_cpu_type = normalizeGpuType(prefs.getString("gpu_cpu_type"), fallback: "cuda");
  }

  await loadSettings();

  final model = ScanningScreenModel();

  // Helper programs keep running after the app is gone unless they are killed
  // here, e.g. when `flutter run` ends the app with SIGTERM.
  if (!Platform.isWindows) {
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint]) {
      signal.watch().listen((_) {
        model.killRunningProcesses();
        exit(0);
      });
    }
  }

  runApp(MaterialApp(home: ScanningScreenView(model)));
}
