import 'package:postgres/postgres.dart';

const ledgerPairCheckpointSetting = 'tentura.lock_gate_ledger';
const _ledgerGateKey = '781, 1';

// Add the pause to the migrated projection in this disposable database only.
// The coordinator holds the gate while both callers acquire their real locks.
Future<int> armLedgerPairCheckpoint(Connection db) async {
  const pairLock = 'PERFORM public.trust_pair_lock(p_subject, p_object);';
  final definition = (await db.execute(
    "SELECT pg_get_functiondef('public.trust_project_pair(text,text)'::regprocedure)",
  )).single.single;
  if (definition is! String || !definition.contains(pairLock)) {
    throw StateError('Cannot locate the projection pair lock');
  }
  await db.execute(
    definition.replaceFirst(pairLock, '''
$pairLock
  IF current_setting('$ledgerPairCheckpointSetting', true) = 'armed' THEN
    PERFORM set_config('$ledgerPairCheckpointSetting', 'reached', true);
    PERFORM pg_advisory_xact_lock($_ledgerGateKey);
  END IF;
'''),
  );
  return holdLedgerPairCheckpoint(db);
}

Future<int> holdLedgerPairCheckpoint(Connection db) async {
  final result = await db.execute(
    'SELECT pg_backend_pid(), pg_advisory_lock($_ledgerGateKey)',
  );
  final pid = result.single.first;
  if (pid is int) return pid;
  throw StateError('Missing ledger checkpoint coordinator PID');
}

Future<void> releaseLedgerPairCheckpoint(Connection db) async {
  await db.execute('SELECT pg_advisory_unlock($_ledgerGateKey)');
}
