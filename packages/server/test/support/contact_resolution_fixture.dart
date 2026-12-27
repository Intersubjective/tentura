import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/trust_ledger_port.dart';
import 'package:tentura_server/domain/use_case/contact_resolution_sweep_case.dart';
import 'package:tentura_server/env.dart';

import 'forward_contact_probe.dart';

/// The deadline sweep over the given ports.
///
/// [trustLedger] is offered, not demanded: the sweep only writes outcomes, so
/// it may or may not still take a ledger. Passing one lets a test see any
/// evidence the sweep records.
ContactResolutionSweepCase buildContactResolutionSweep({
  required MutatingUnitOfWorkPort unitOfWork,
  required ForwardEdgeRepositoryPort forwardEdgeRepository,
  required TrustLedgerPort trustLedger,
  required Env env,
  required Logger logger,
}) {
  final arguments = <Symbol, Object?>{
    #unitOfWork: unitOfWork,
    #forwardEdgeRepository: forwardEdgeRepository,
    #env: env,
    #logger: logger,
  };
  const Function create = ContactResolutionSweepCase.new;
  try {
    return Function.apply(create, const [], {
          ...arguments,
          #trustLedger: trustLedger,
        })
        as ContactResolutionSweepCase;
    // ignore: avoid_catching_errors, the constructor has no ledger parameter
  } on NoSuchMethodError {
    return Function.apply(create, const [], arguments)
        as ContactResolutionSweepCase;
  }
}

/// Whether [sql] claims overdue contacts: it takes edge rows, skipping those
/// another worker holds.
bool isContactClaim(String sql) =>
    sql.contains('beacon_forward_edge') &&
    RegExp(r'SKIP\s+LOCKED', caseSensitive: false).hasMatch(sql);

/// Records that [userId] first opened [beaconId] at [at]; null stands for an
/// opening from before opening times were kept.
Future<void> seedOpening(
  Session db, {
  required String userId,
  required String beaconId,
  required DateTime? at,
}) async {
  final parameters = {'user': userId, 'beacon': beaconId};
  if (at == null) {
    await db.execute(
      Sql.named(
        'INSERT INTO public.beacon_field_seen (user_id, beacon_id) '
        'VALUES (@user, @beacon)',
      ),
      parameters: parameters,
    );
    // Holds whether or not the column has a default.
    if (await _keepsOpeningTime(db)) {
      await db.execute(
        Sql.named(
          'UPDATE public.beacon_field_seen SET opened_at = NULL '
          'WHERE user_id = @user AND beacon_id = @beacon',
        ),
        parameters: parameters,
      );
    }
    return;
  }
  await expectOpeningTimeKept(db);
  await db.execute(
    Sql.named(
      'INSERT INTO public.beacon_field_seen (user_id, beacon_id, opened_at) '
      'VALUES (@user, @beacon, @at::timestamptz)',
    ),
    parameters: {...parameters, 'at': at.toUtc().toIso8601String()},
  );
}

Future<void> expectOpeningTimeKept(Session db) async => expect(
  await _keepsOpeningTime(db),
  isTrue,
  reason: 'beacon_field_seen must keep when an item was first opened',
);

Future<bool> _keepsOpeningTime(Session db) async => (await db.execute(
  'SELECT 1 FROM information_schema.columns '
  "WHERE table_schema = 'public' AND table_name = 'beacon_field_seen' "
  "AND column_name = 'opened_at'",
)).isNotEmpty;

/// Another Request that reached the recipient of [edgeId] from a different
/// person, a day before that edge did. Opening it is what makes the recipient
/// pass [edgeId] over. Returns the Request's id.
Future<String> seedOtherForward(Session db, String edgeId) async {
  const sender = 'Uothersender01';
  const beacon = 'Botherrequest1';
  await db.execute(
    'INSERT INTO public."user" (id, display_name, public_key) '
    "VALUES ('$sender', 'Other sender', 'key-$sender') "
    'ON CONFLICT DO NOTHING',
  );
  await db.execute(
    'INSERT INTO public.beacon (id, user_id, title, description, status) '
    "VALUES ('$beacon', '$sender', 'Another Request', '', 0) "
    'ON CONFLICT DO NOTHING',
  );
  await db.execute(
    Sql.named('''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, created_at)
SELECT '$beacon', '$sender', recipient_id, created_at - interval '1 day'
FROM public.beacon_forward_edge WHERE id = @id
'''),
    parameters: {'id': edgeId},
  );
  return beacon;
}

/// Makes [edgeId] unresolved and overdue, with the openings that lead the
/// sweep to [outcome] (6, 7 or 8). [otherBeaconId] is from [seedOtherForward].
/// The edge keeps its creation time, which the sender can see.
Future<void> prepareSweepOutcome(
  Session db, {
  required String edgeId,
  required String otherBeaconId,
  required int outcome,
}) async {
  final edge = (await db.execute(
    Sql.named('''
UPDATE public.beacon_forward_edge
SET contact_outcome = NULL, contact_resolved_at = NULL,
    contact_deadline_at = created_at + interval '2 milliseconds'
WHERE id = @id
RETURNING beacon_id, recipient_id, created_at + interval '1 millisecond'
'''),
    parameters: {'id': edgeId},
  )).single;
  final beacon = edge[0]! as String;
  final recipient = edge[1]! as String;
  await db.execute(
    Sql.named(
      'DELETE FROM public.beacon_field_seen '
      'WHERE user_id = @user AND beacon_id IN (@beacon, @other)',
    ),
    parameters: {'user': recipient, 'beacon': beacon, 'other': otherBeaconId},
  );
  if (outcome == outcomeNoEvidence) return;
  await seedOpening(
    db,
    userId: recipient,
    beaconId: outcome == outcomeOpenedSilent ? beacon : otherBeaconId,
    at: edge[2]! as DateTime,
  );
}

/// Logs every call of `trust_project_pair`, whoever makes it, until
/// [stopLoggingTrustProjections]. Both change the function in one transaction,
/// so a failure leaves the real one in place.
Future<void> logTrustProjections(Connection db) => db.runTx((tx) async {
  await tx.execute(
    'CREATE TABLE public.test_trust_projection (subject text, object text)',
  );
  await tx.execute(
    'ALTER FUNCTION public.trust_project_pair(text, text) '
    'RENAME TO test_real_trust_project_pair',
  );
  await tx.execute(r'''
CREATE FUNCTION public.trust_project_pair(p_subject text, p_object text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.test_trust_projection VALUES (p_subject, p_object);
  PERFORM public.test_real_trust_project_pair(p_subject, p_object);
END;
$$
''');
});

Future<void> stopLoggingTrustProjections(Connection db) => db.runTx((tx) async {
  await tx.execute('DROP FUNCTION public.trust_project_pair(text, text)');
  await tx.execute(
    'ALTER FUNCTION public.test_real_trust_project_pair(text, text) '
    'RENAME TO trust_project_pair',
  );
  await tx.execute('DROP TABLE public.test_trust_projection');
});

Future<List<(String, String)>> loggedTrustProjections(Session db) async => [
  for (final row in await db.execute(
    'SELECT subject, object FROM public.test_trust_projection ORDER BY 1, 2',
  ))
    (row[0]! as String, row[1]! as String),
];
