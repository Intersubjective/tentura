import 'package:postgres/postgres.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';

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
  final end = definition.lastIndexOf('\nEND;');
  if (end < 0) throw StateError('Cannot locate the end of the projection');

  String checkpoint(String armedValue) =>
      '''

  IF current_setting('$ledgerPairCheckpointSetting', true) = '$armedValue' THEN
    PERFORM set_config('$ledgerPairCheckpointSetting', 'reached', true);
    PERFORM pg_advisory_xact_lock_shared($_ledgerGateKey);
  END IF;
''';

  // Both writers can pass the gate once opened, without blocking each other
  // on the fixture lock. The transaction-local setting pauses only one pair.
  await db.execute(
    definition
        .replaceRange(
          end,
          end,
          checkpoint(LockStepHook.ledgerAfterProjectedPair),
        )
        .replaceFirst(
          pairLock,
          '$pairLock${checkpoint(LockStepHook.ledgerAfterPair)}',
        ),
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
