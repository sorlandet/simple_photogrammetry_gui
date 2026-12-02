import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/main.dart';

/// Default pipeline settings. The pipeline reads the global variables in
/// main.dart; these are their starting values and what Reset restores.
abstract final class Defaults {
  static const maxCpuThreads = "-1";
  static const splatTrainingSteps = "30000";
  static const featureMatchingType = "exhaustive_matcher";
  static const sequentialMatcherOverlap = "30";
  static const meshingType = "poissonrecon";
  static const meshingExtraFlags = "--target-face-num 0 --crop-to-roi 1 --roi-border 10";
  static const poissonExtraFlags = "--pointWeight 10 --samplesPerNode 2 --confidence";
  static const surfaceTrimmerExtraFlags = "--removeIslands";
}

class _Setting {
  const _Setting(this.key, this.defaultValue, this.read, this.write);

  final String key;
  final String defaultValue;
  final String Function() read;
  final void Function(String value) write;
}

// One row per saved setting, so loading, saving and resetting cannot drift apart.
final _settings = [
  _Setting("max_cpu_threads", Defaults.maxCpuThreads, () => global_max_cpu_threads, (v) => global_max_cpu_threads = v),
  _Setting("splat_training_steps", Defaults.splatTrainingSteps, () => splat_training_steps, (v) => splat_training_steps = v),
  _Setting("feature_matching_type", Defaults.featureMatchingType, () => feature_matching_type, (v) => feature_matching_type = v),
  _Setting("sequential_matcher_overlap", Defaults.sequentialMatcherOverlap, () => sequential_matcher_overlap, (v) => sequential_matcher_overlap = v),
  _Setting("meshing_type", Defaults.meshingType, () => meshing_type, (v) => meshing_type = v),
  _Setting("meshing_extra_flags", Defaults.meshingExtraFlags, () => meshingExtraFlags, (v) => meshingExtraFlags = v),
  _Setting("poisson_extra_flags", Defaults.poissonExtraFlags, () => poissonExtraFlags, (v) => poissonExtraFlags = v),
  _Setting("surface_trimmer_extra_flags", Defaults.surfaceTrimmerExtraFlags, () => surfaceTrimmerExtraFlags, (v) => surfaceTrimmerExtraFlags = v),
];

Future<void> loadSettings() async {
  final prefs = await SharedPreferences.getInstance();
  for (final setting in _settings) {
    setting.write(prefs.getString(setting.key) ?? setting.defaultValue);
  }
}

Future<void> saveSettings() async {
  final prefs = await SharedPreferences.getInstance();
  for (final setting in _settings) {
    await prefs.setString(setting.key, setting.read());
  }
}

Future<void> resetSettings() async {
  for (final setting in _settings) {
    setting.write(setting.defaultValue);
  }
  await saveSettings();
}
