import 'package:drift/drift.dart';

import 'postgres_advisory_lock_sql.dart';

export 'postgres_advisory_lock_sql.dart'
    show
        lockAdvisorySessionScopeSql,
        ownerGraphScopeName,
        unlockAdvisorySessionScopeSql;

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
  await db.customStatement(lockAdvisoryScopeSql, [name]);
}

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
        'SELECT $function($advisoryScopeKeySql) AS acquired',
        variables: [Variable<String>(name)],
      )
      .getSingle();
  return row.read<bool>('acquired');
}
