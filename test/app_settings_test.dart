import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/main.dart';
import 'package:simple_photogrammetry_gui/settings/app_settings.dart';

void main() {
  test('a fresh install loads the defaults', () async {
    SharedPreferences.setMockInitialValues({});
    splat_training_steps = "123";
    await loadSettings();
    expect(splat_training_steps, Defaults.splatTrainingSteps);
    expect(feature_matching_type, Defaults.featureMatchingType);
    expect(meshing_type, Defaults.meshingType);
  });

  test('saved settings survive a restart', () async {
    SharedPreferences.setMockInitialValues({});
    splat_training_steps = "5000";
    feature_matching_type = "sequential_matcher";
    await saveSettings();

    splat_training_steps = Defaults.splatTrainingSteps;
    feature_matching_type = Defaults.featureMatchingType;
    await loadSettings();
    expect(splat_training_steps, "5000");
    expect(feature_matching_type, "sequential_matcher");
  });

  test('learned matching is saved with the other settings', () async {
    SharedPreferences.setMockInitialValues({});
    feature_matching_type = "learned";
    await saveSettings();

    feature_matching_type = Defaults.featureMatchingType;
    await loadSettings();
    expect(feature_matching_type, "learned");
  });

  test('reset restores and saves the defaults', () async {
    SharedPreferences.setMockInitialValues({
      "splat_training_steps": "5000",
      "meshing_type": "openmvs",
    });
    await loadSettings();
    await resetSettings();
    expect(splat_training_steps, Defaults.splatTrainingSteps);
    expect(meshing_type, Defaults.meshingType);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString("splat_training_steps"),
      Defaults.splatTrainingSteps,
    );
  });
}
