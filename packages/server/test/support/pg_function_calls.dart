import 'package:postgres/postgres.dart';

/// How many times each of the `public` functions [names] runs while [sql]
/// executes, counted from `pg_stat_xact_user_functions` inside a rolled-back
/// transaction.
///
/// The view reads the backend's pending counters, which may still hold calls
/// from earlier transactions, so the count is the difference across [sql].
Future<Map<String, int>> pgFunctionCalls(
  Connection writer,
  List<String> names,
  String sql, {
  Object? parameters,
}) async {
  Future<Map<String, int>> counters() async {
    final rows = await writer.execute(
      Sql.named('''
SELECT funcname, calls::int
FROM pg_stat_xact_user_functions
WHERE schemaname = 'public' AND funcname = ANY(@names)
'''),
      parameters: {'names': TypedValue(Type.textArray, names)},
    );
    return {for (final row in rows) row[0]! as String: row[1]! as int};
  }

  await writer.execute('BEGIN');
  try {
    await writer.execute("SET LOCAL track_functions = 'all'");
    final before = await counters();
    await writer.execute(sql, parameters: parameters);
    final after = await counters();
    return {
      for (final name in names) name: (after[name] ?? 0) - (before[name] ?? 0),
    };
  } finally {
    await writer.execute('ROLLBACK');
  }
}
