import 'dart:io';

// Brush draws its training progress only when its output is a terminal. On
// macOS the app therefore starts it through `script`, which provides one, and
// reads the progress back out of that terminal output: colour and cursor codes,
// and a carriage-return redraw several times a second.

class BrushProgress {
  const BrushProgress(this.step, this.totalSteps, this.stepsPerSecond);

  final int step;
  final int totalSteps;
  final double stepsPerSecond;

  double get fraction => totalSteps == 0 ? 0 : step / totalSteps;

  Duration? get remaining => stepsPerSecond > 0
      ? Duration(seconds: ((totalSteps - step) / stepsPerSecond).round())
      : null;
}

final _terminalCodes = RegExp(r'\x1B\[[0-9;?]*[A-Za-z]');
// e.g. "[21s] ◍◍◍○○○     160/300     Steps (8.0833/s, 17s remaining)"
final _progress = RegExp(r'(\d+)/(\d+)\s+Steps\s+\((\d+(?:\.\d+)?)/s');
final _splatCount = RegExp(r'Current splat count (\d+)');
final _leadingSymbols = RegExp(r'^[^\p{L}\p{N}]+', unicode: true);

BrushProgress? parseBrushProgress(String line) {
  final match = _progress.firstMatch(line.replaceAll(_terminalCodes, ''));
  if (match == null) return null;
  return BrushProgress(int.parse(match[1]!), int.parse(match[2]!), double.parse(match[3]!));
}

int? parseSplatCount(String line) {
  final match = _splatCount.firstMatch(line);
  return match == null ? null : int.parse(match[1]!);
}

/// A status line's text without terminal codes or the spinner glyph in front.
String brushMessage(String line) =>
    line.replaceAll(_terminalCodes, '').replaceFirst(_leadingSymbols, '').trim();

/// "16,000 / 30,000 steps · 25.3 steps/s · about 9 min left · 1,234,567 splats"
String describeProgress(BrushProgress progress, int? splatCount) {
  final remaining = progress.remaining;
  return [
    "${_grouped(progress.step)} / ${_grouped(progress.totalSteps)} steps",
    "${progress.stepsPerSecond.toStringAsFixed(1)} steps/s",
    if (remaining != null) "about ${formatRemaining(remaining)} left",
    if (splatCount != null) "${_grouped(splatCount)} splats",
  ].join(" · ");
}

String _grouped(int number) =>
    number.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// "1 h 05 min", "12 min" or "45 s".
String formatRemaining(Duration remaining) {
  if (remaining.inHours > 0) {
    return "${remaining.inHours} h ${(remaining.inMinutes % 60).toString().padLeft(2, '0')} min";
  }
  if (remaining.inMinutes > 0) return "${remaining.inMinutes} min";
  return "${remaining.inSeconds} s";
}

/// The command that runs [executable] with a terminal attached. Only macOS is
/// wired up (Linux's `script` takes different arguments); elsewhere Brush runs
/// unchanged and no progress is shown.
(String, List<String>) withTerminal(String executable, List<String> arguments) {
  if (Platform.isMacOS) {
    return ('script', ['-q', '/dev/null', executable, ...arguments]);
  }
  return (executable, arguments);
}
