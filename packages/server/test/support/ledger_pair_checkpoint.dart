import 'package:postgres/postgres.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';

const ledgerPairCheckpointSetting = 'tentura.lock_gate_ledger';
const _sqlGateKey = '781, 1';
const waitAtSqlCheckpoint =
    'PERFORM pg_advisory_xact_lock_shared($_sqlGateKey);';

// Add the pause to the migrated projection in this disposable database only.
// The coordinator holds the gate while both callers acquire their real locks.
Future<int> armLedgerPairCheckpoint(
  Connection db, {
  String? deliveryEngagementPoint,
}) async {
  const pairLock = 'PERFORM public.trust_pair_lock(p_subject, p_object);';
  final definition = (await db.execute(
    "SELECT pg_get_functiondef('public.trust_project_pair(text,text)'::regprocedure)",
  )).single.single;
  if (definition is! String || !definition.contains(pairLock)) {
    throw StateError('Cannot locate the projection pair lock');
  }
  final end = definition.lastIndexOf('\nEND;');
  if (end < 0) throw StateError('Cannot locate the end of the projection');

  const contactProjection = 'tentura.lock_gate_contact_projection';
  if (deliveryEngagementPoint != null) {
    await db.execute(
      "ALTER FUNCTION public.contact_engage(text, text) SET $contactProjection = 'on'",
    );
  }

  String checkpoint(String armedValue, {String condition = ''}) =>
      '''

  IF current_setting('$ledgerPairCheckpointSetting', true) = '$armedValue'$condition THEN
    PERFORM set_config('$ledgerPairCheckpointSetting', 'reached', true);
    $waitAtSqlCheckpoint
  END IF;
''';

  final engagementCheckpoint = deliveryEngagementPoint == null
      ? ''
      : checkpoint(
          deliveryEngagementPoint,
          condition: " AND current_setting('$contactProjection', true) = 'on'",
        );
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
          '$pairLock${checkpoint(LockStepHook.ledgerAfterPair)}'
          '$engagementCheckpoint',
        ),
  );
  return holdSqlCheckpoint(db);
}

Future<int> holdSqlCheckpoint(Connection db) async {
  final result = await db.execute(
    'SELECT pg_backend_pid(), pg_advisory_lock($_sqlGateKey)',
  );
  final pid = result.single.first;
  if (pid is int) return pid;
  throw StateError('Missing SQL checkpoint coordinator PID');
}

Future<void> releaseSqlCheckpoint(Connection db) async {
  await db.execute('SELECT pg_advisory_unlock($_sqlGateKey)');
}
