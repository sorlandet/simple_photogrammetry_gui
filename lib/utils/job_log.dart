import 'dart:async';
import 'dart:io';

/// Name of the log written into a job's output folder.
const jobLogFileName = 'job.log';

/// Output lines held in memory before a chunk is written. Commands are written
/// at once. A short timer also writes a partial chunk, so quitting or a crash
/// keeps the lines from the last couple of seconds without flushing every line
/// a chatty tool prints.
const jobLogFlushEvery = 32;

const _flushDelay = Duration(seconds: 2);

class JobLog {
  JobLog(
    this.file, {
    DateTime Function()? clock,
    this.flushEvery = jobLogFlushEvery,
  }) : _clock = clock ?? DateTime.now;

  final File file;
  final int flushEvery;
  final DateTime Function() _clock;
  final StringBuffer _pending = StringBuffer();
  int _pendingLines = 0;
  Timer? _timer;

  /// The full command line, written to disk before the program is started.
  void command(String executable, List<String> arguments) {
    write('\$ ${formatCommand(executable, arguments)}');
    flush();
  }

  /// One or more lines. Each line is stamped. Empty lines are skipped.
  void write(String text) {
    for (final line in text.split('\n')) {
      if (line.isEmpty) continue;
      _pending.write(formatLogStamp(_clock()));
      _pending.write(' ');
      _pending.writeln(line);
      _pendingLines++;
      if (_pendingLines >= flushEvery) flush();
    }
    if (_pendingLines > 0) {
      _timer ??= Timer(_flushDelay, flush);
    }
  }

  /// Writes the buffered lines and waits until they are on disk.
  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_pendingLines == 0) return;
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      _pending.toString(),
      mode: FileMode.append,
      flush: true,
    );
    _pending.clear();
    _pendingLines = 0;
  }
}

/// `2026-12-02 16:34:05`, from the clock's own fields.
String formatLogStamp(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${time.year.toString().padLeft(4, '0')}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

/// The executable and its arguments, quoted the way a shell would quote them.
String formatCommand(String executable, List<String> arguments) =>
    [executable, ...arguments].map(quoteArgument).join(' ');

String quoteArgument(String argument) {
  if (argument.isEmpty || argument.contains(RegExp(r'''[\s"'$`\\]'''))) {
    return "'${argument.replaceAll("'", r"'\''")}'";
  }
  return argument;
}
