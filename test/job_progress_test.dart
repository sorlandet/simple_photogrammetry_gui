import 'package:flutter_test/flutter_test.dart';
import 'package:simple_photogrammetry_gui/utils/dense_progress.dart';
import 'package:simple_photogrammetry_gui/utils/step_times.dart';

void main() {
  test('formatElapsed', () {
    expect(formatElapsed(Duration.zero), '0 s');
    expect(formatElapsed(const Duration(seconds: 45)), '45 s');
    expect(formatElapsed(const Duration(seconds: 90)), '1 min 30 s');
    expect(formatElapsed(const Duration(minutes: 2)), '2 min');
    expect(formatElapsed(const Duration(hours: 1, minutes: 5)), '1 h 05 min');
  });

  test('a step is timed when it finishes, and Done uses the whole job', () {
    var now = DateTime(2026, 12, 2, 12);
    final clock = StepClock(clock: () => now);

    clock.start('1/10 Sift Extraction');
    now = now.add(const Duration(seconds: 90));
    expect(clock.finish(), '1/10 Sift Extraction · 1 min 30 s');

    clock.start('7/10 Densifying Point Cloud');
    now = now.add(const Duration(minutes: 4, seconds: 5));
    expect(clock.finish(), '7/10 Densifying Point Cloud · 4 min 5 s');

    now = now.add(const Duration(seconds: 1));
    expect(formatElapsed(clock.elapsed), '5 min 36 s');
  });

  test('depth-map lines advance, and a repeated image starts the next pass', () {
    final reader = DenseReader();

    expect(reader.read('nothing useful'), isNull);
    expect(
      describeDenseProgress(
        reader.read(
          '13:29:52 [ScnDense] Selecting images for dense reconstruction completed: 33 images (5ms)',
        )!,
      ),
      'Depth maps 0 of 33',
    );

    // Image numbers are not a count: 8 finishes before 1.
    reader.read(
      '13:29:53 [App     ] Depth-map for image   8 estimated via Metal: 535x951 (122ms)',
    );
    final second = reader.read(
      '13:29:53 [App     ] Depth-map for image   1 estimated via Metal: 536x953 (244ms)',
    )!;
    expect(describeDenseProgress(second), 'Depth maps 2 of 33');
    expect(second.fraction, closeTo(2 / 33, 1e-9));

    final again = reader.read(
      '13:29:56 [App     ] Depth-map for image   8 estimated via Metal: 535x951 (51ms)',
    )!;
    expect(describeDenseProgress(again), 'Depth maps 1 of 33 · pass 2');
  });

  test('preparing images is not the total', () {
    final reader = DenseReader();
    expect(
      reader.read(
        'Preparing images for dense reconstruction completed: 62 images (3ms)',
      ),
      isNull,
    );
  });
}
