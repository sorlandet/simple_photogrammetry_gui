import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_photogrammetry_gui/about/about_dialog.dart';

Future<void> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AppAboutDialog(
          toolVersions: Future.value({
            "COLMAP": "4.2.1 (CPU build)",
            "Brush": "0.3.0",
          }),
          hardware: Future.value("GPU: Test GPU (Metal 3)"),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('overview shows the hardware line', (tester) async {
    await _open(tester);
    for (final tab in [
      "Overview",
      "Pipeline",
      "Turntable",
      "Technologies",
      "Shooting tips",
    ]) {
      expect(find.text(tab), findsOneWidget);
    }
    expect(find.text("GPU: Test GPU (Metal 3)"), findsOneWidget);
  });

  testWidgets('Turntable explains capture and where to review the results', (
    tester,
  ) async {
    await _open(tester);
    await tester.tap(find.text('Turntable'));
    await tester.pumpAndSettle();
    expect(find.textContaining('120, 90, 72, or 36'), findsOneWidget);
    expect(find.textContaining('Sources → Masks'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Dense → Wheel analysis'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('Check five-spoke symmetry'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Mesh → Advancing front'),
      180,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('loads an existing TSDF mesh'), findsOneWidget);
  });

  testWidgets('pipeline lists both flows', (tester) async {
    await _open(tester);
    await tester.tap(find.text("Pipeline"));
    await tester.pumpAndSettle();
    expect(find.text("Photogrammetry: photos → textured mesh"), findsOneWidget);
    // Rows further down are only built once scrolled into view.
    await tester.scrollUntilVisible(
      find.text("Dense point cloud · OpenMVS DensifyPointCloud"),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      find.text("Dense point cloud · OpenMVS DensifyPointCloud"),
      findsOneWidget,
    );
  });

  testWidgets('technologies show the detected versions', (tester) async {
    await _open(tester);
    await tester.tap(find.text("Technologies"));
    await tester.pumpAndSettle();
    expect(find.text("4.2.1 (CPU build)"), findsOneWidget);
    expect(find.text("AGPL-3.0"), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text("0.3.0"),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text("0.3.0"), findsOneWidget);
  });
}
