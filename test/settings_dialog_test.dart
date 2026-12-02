import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_photogrammetry_gui/main.dart';
import 'package:simple_photogrammetry_gui/settings/app_settings.dart';
import 'package:simple_photogrammetry_gui/settings/settings_dialog.dart';
import 'package:simple_photogrammetry_gui/utils/feature_matching.dart';

Future<void> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    const MaterialApp(home: Scaffold(body: SettingsDialog())),
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await resetSettings();
  });

  testWidgets('shows the four tabs', (tester) async {
    await _open(tester);
    for (final tab in [
      "General",
      "Photogrammetry",
      "Gaussian Splatting",
      "Advanced",
    ]) {
      expect(find.text(tab), findsOneWidget);
    }
  });

  testWidgets('sequential matching reveals the overlap field', (tester) async {
    await _open(tester);
    await tester.tap(find.text("Photogrammetry"));
    await tester.pumpAndSettle();
    expect(find.text("Photos to compare each one with"), findsNothing);

    await tester.tap(find.text("Video or sequence"));
    await tester.pumpAndSettle();
    expect(feature_matching_type, "sequential_matcher");
    expect(find.text("Photos to compare each one with"), findsOneWidget);
  });

  testWidgets('learned matching is saved and explains the CPU cost', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(find.text("Photogrammetry"));
    await tester.pumpAndSettle();

    await tester.tap(find.text("Learned features"));
    await tester.pumpAndSettle();
    expect(feature_matching_type, learnedMatchingType);
    expect(
      find.text(
        "Slower on the CPU, but more robust. ALIKED and LightGlue replace SIFT.",
      ),
      findsOneWidget,
    );
    expect(find.text("Photos to compare each one with"), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString("feature_matching_type"), learnedMatchingType);

    await tester.tap(find.text("Reset to defaults"));
    await tester.pumpAndSettle();
    expect(feature_matching_type, Defaults.featureMatchingType);
  });

  testWidgets(
    'the preview preset sets and saves 5,000 steps; reset restores 30,000',
    (tester) async {
      await _open(tester);
      await tester.tap(find.text("Gaussian Splatting"));
      await tester.pumpAndSettle();

      await tester.tap(find.text("Preview · 5,000"));
      await tester.pumpAndSettle();
      expect(splat_training_steps, "5000");
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString("splat_training_steps"), "5000");

      await tester.tap(find.text("Reset to defaults"));
      await tester.pumpAndSettle();
      expect(splat_training_steps, Defaults.splatTrainingSteps);
    },
  );
}
