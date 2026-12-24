import 'dart:io';

import 'package:postgres/postgres.dart';

/// Each call commits a bounded batch. After an interrupted upgrade, the
/// current document revisions in PostgreSQL identify the remaining work.
Future<int> backfillFieldContent(Connection connection) async {
  final timer = Stopwatch()..start();
  var processed = 0;
  while (true) {
    final result = await connection.execute(
      'SELECT public.backfill_field_content(100)',
    );
    final count = result.single.single;
    if (count is! int || count < 0) {
      throw StateError('Invalid Field backfill count');
    }
    if (count == 0) break;
    processed += count;
  }
  timer.stop();
  stdout.writeln(
    'Field backfill processed=$processed elapsed_ms=${timer.elapsedMilliseconds}',
  );
  return processed;
}
