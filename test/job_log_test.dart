import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:simple_photogrammetry_gui/utils/job_log.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('spg-job-log-');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  JobLog open({int flushEvery = 4, DateTime? now}) {
    return JobLog(
      File(path.join(root.path, jobLogFileName)),
      flushEvery: flushEvery,
      clock: now == null ? null : () => now,
    );
  }

  test('formatCommand quotes arguments that a shell would quote', () {
    expect(
      formatCommand('colmap', [
        'feature_extractor',
        '--image_path',
        '/tmp/my photos',
        '',
      ]),
      "colmap feature_extractor --image_path '/tmp/my photos' ''",
    );
    expect(
      formatCommand('/tools/bin/colmap', ['exhaustive_matcher']),
      '/tools/bin/colmap exhaustive_matcher',
    );
  });

  test('a command is stamped and on disk before the next line is buffered', () {
    final log = open(now: DateTime(2026, 12, 2, 16, 34, 5));

    log.command('/tools/colmap', [
      'feature_extractor',
      '--database_path',
      '/out/db',
    ]);
    log.write('still buffered');

    final lines = log.file.readAsLinesSync();
    expect(lines, [
      "2026-12-02 16:34:05 \$ /tools/colmap feature_extractor --database_path /out/db",
    ]);
    log.flush();
    expect(
      log.file.readAsLinesSync().last,
      '2026-12-02 16:34:05 still buffered',
    );
  });

  test(
    'output is written in chunks, and a chunk already written stays on disk',
    () {
      final log = open(flushEvery: 3, now: DateTime(2026, 12, 2, 16, 34, 5));

      log.write('one');
      log.write('two');
      expect(log.file.existsSync(), isFalse);

      log.write('three');
      expect(log.file.readAsLinesSync(), [
        '2026-12-02 16:34:05 one',
        '2026-12-02 16:34:05 two',
        '2026-12-02 16:34:05 three',
      ]);

      log.write('four');
      expect(
        log.file.readAsLinesSync(),
        isNot(contains('2026-12-02 16:34:05 four')),
      );
      log.flush();
      expect(log.file.readAsLinesSync().last, '2026-12-02 16:34:05 four');
    },
  );

  test('later runs append', () {
    final log = open(now: DateTime(2026, 12, 2, 16, 34, 5));
    log.write('first');
    log.flush();

    final again = open(now: DateTime(2026, 12, 2, 17, 0, 0));
    again.write('second');
    again.flush();

    expect(log.file.readAsLinesSync(), [
      '2026-12-02 16:34:05 first',
      '2026-12-02 17:00:00 second',
    ]);
  });
}
