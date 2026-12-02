import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_photogrammetry_gui/utils/brush_progress.dart';

// Lines captured from Brush v0.3.0 running under `script` on macOS.
const progressLine = '[21s] \x1b[36m◍◍◍◍◍◍◍◍◍◍◍◍◍◍◍◍◍◍◍◍◍○\x1b[34m○○○○○○○○○○○○○○○○○○\x1b[0m\x1b[0m'
    '     160/300     Steps (8.0833/s, 17s remaining)';
const splatCountLine = '\x1b[34mℹ️\x1b[0m Current splat count 6085'
    '                                                     \x1b[4A';
const loadingLine = '\x1b[2K\x1b[2A\x1b[34m█🖌️     \x1b[0m Loading dataset with 11 training, 0 eval views';

void main() {
  group('parseBrushProgress', () {
    test('reads step, total and speed from a terminal progress line', () {
      final progress = parseBrushProgress(progressLine)!;
      expect(progress.step, 160);
      expect(progress.totalSteps, 300);
      expect(progress.stepsPerSecond, closeTo(8.0833, 1e-9));
      expect(progress.fraction, closeTo(160 / 300, 1e-9));
      expect(progress.remaining, const Duration(seconds: 17));
    });

    test('ignores lines that are not progress', () {
      expect(parseBrushProgress(splatCountLine), isNull);
      expect(parseBrushProgress(loadingLine), isNull);
    });
  });

  test('parseSplatCount reads the refine message', () {
    expect(parseSplatCount(brushMessage(splatCountLine)), 6085);
    expect(parseSplatCount(brushMessage(loadingLine)), isNull);
  });

  test('brushMessage drops terminal codes and the spinner glyph', () {
    expect(brushMessage(loadingLine), 'Loading dataset with 11 training, 0 eval views');
    expect(brushMessage(splatCountLine), endsWith('Current splat count 6085'));
  });

  test('describeProgress', () {
    expect(describeProgress(const BrushProgress(16000, 30000, 25.34), 1234567),
        '16,000 / 30,000 steps · 25.3 steps/s · about 9 min left · 1,234,567 splats');
    expect(describeProgress(const BrushProgress(5, 300, 0), null), '5 / 300 steps · 0.0 steps/s');
  });

  test('formatRemaining', () {
    expect(formatRemaining(const Duration(seconds: 45)), '45 s');
    expect(formatRemaining(const Duration(minutes: 12, seconds: 30)), '12 min');
    expect(formatRemaining(const Duration(hours: 1, minutes: 5)), '1 h 05 min');
  });

  test('withTerminal runs Brush through script on macOS', () {
    final (command, arguments) = withTerminal('/bin/brush_app', ['images', '--total-steps', '300']);
    expect(command, 'script');
    expect(arguments, ['-q', '/dev/null', '/bin/brush_app', 'images', '--total-steps', '300']);
  }, skip: Platform.isMacOS ? false : 'Only macOS runs Brush under a terminal');
}
