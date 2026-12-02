import 'package:drift/drift.dart';

const _advisoryKey = r'hashtextextended($1, 4242)';

/// Calls [onWait] if the lock is held, before blocking on its release.
Future<void> lockAdvisoryScope(
  DatabaseConnectionUser db,
  String name, {
  void Function()? onWait,
}) async {
  if (onWait != null) {
    if (await tryLockAdvisoryScope(db, name)) return;
    onWait();
  }
  await db.customStatement('SELECT pg_advisory_xact_lock($_advisoryKey)', [
    name,
  ]);
}

const lockAdvisorySessionScopeSql = 'SELECT pg_advisory_lock($_advisoryKey)';
const unlockAdvisorySessionScopeSql =
    'SELECT pg_advisory_unlock($_advisoryKey)';

Future<bool> tryLockAdvisorySessionScope(
  DatabaseConnectionUser db,
  String name,
) => _tryLock(db, 'pg_try_advisory_lock', name);

Future<bool> tryLockAdvisoryScope(DatabaseConnectionUser db, String name) =>
    _tryLock(db, 'pg_try_advisory_xact_lock', name);

Future<bool> _tryLock(
  DatabaseConnectionUser db,
  String function,
  String name,
) async {
  final row = await db
      .customSelect(
        'SELECT $function($_advisoryKey) AS acquired',
        variables: [Variable<String>(name)],
      )
      .getSingle();
  return row.read<bool>('acquired');
}
