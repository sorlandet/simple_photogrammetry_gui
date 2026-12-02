/// "45 s", "1 min 30 s", "2 min", "1 h 05 min".
String formatElapsed(Duration duration) {
  final seconds = duration.inSeconds;
  if (seconds < 60) return '$seconds s';
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  if (minutes < 60) {
    return rest == 0 ? '$minutes min' : '$minutes min $rest s';
  }
  final hours = minutes ~/ 60;
  final min = minutes % 60;
  return '$hours h ${min.toString().padLeft(2, '0')} min';
}

/// Times each pipeline step from when its status appears until the next one.
class StepClock {
  StepClock({DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  final lines = <String>[];
  DateTime? _jobStarted;
  DateTime? _stepStarted;
  String? _label;

  String? get label => _label;

  void start(String label) {
    _jobStarted ??= _now();
    _label = label;
    _stepStarted = _now();
  }

  /// The finished step, "1/10 Sift Extraction · 1 min 30 s", or null when none is open.
  String? finish() {
    if (_stepStarted == null || _label == null) return null;
    final line = '$_label · ${formatElapsed(_now().difference(_stepStarted!))}';
    lines.add(line);
    _stepStarted = null;
    _label = null;
    return line;
  }

  Duration get elapsed {
    final start = _jobStarted;
    if (start == null) return Duration.zero;
    return _now().difference(start);
  }
}
