@Tags(['pg'])
library;

import 'package:drift_postgres/drift_postgres.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/trust_ledger_repository.dart';
import 'package:tentura_server/domain/use_case/contact_resolution_sweep_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/contact_resolution_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/transaction_statement_recorder.dart';

const _due = 450;
const _beaconId = 'Bdrain0beacon';
const _senderId = 'Udrain0sender';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONTACT_RESOLUTION_DRAIN_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_contact_drain',
  );
  final reachable = await canReachPostgresAdmin(target);
  final skipReason = reachable
      ? false as Object
      : 'Postgres admin database not reachable for disposable test target';

  group('contact resolution backlog draining', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late TenturaDb database;

    // Production SQL on the real database, with every lane hold recorded.
    late TransactionStatementRecorder recorder;
    late TenturaDb recordedDatabase;

    ContactResolutionSweepCase sweepWith(Env env) =>
        buildContactResolutionSweep(
          unitOfWork: MutatingUnitOfWork(recordedDatabase),
          forwardEdgeRepository: ForwardEdgeRepository(recordedDatabase),
          trustLedger: TrustLedgerRepository(recordedDatabase),
          env: env,
          logger: Logger('ContactResolutionBacklogDrainPgTest'),
        );

    Future<int> unresolved() async =>
        (await writer.execute(
              'SELECT count(*)::int FROM public.beacon_forward_edge '
              'WHERE contact_resolved_at IS NULL',
            )).single.single!
            as int;

    /// How many contacts hold each outcome; unresolved ones are left out.
    Future<Map<int?, int>> outcomes() async => {
      for (final row in await writer.execute(
        'SELECT contact_outcome, count(*)::int '
        'FROM public.beacon_forward_edge '
        "WHERE beacon_id = '$_beaconId' AND contact_resolved_at IS NOT NULL "
        'GROUP BY 1 ORDER BY 1',
      ))
        row[0] as int?: row[1]! as int,
    };

    /// Numbers of the resolved contacts, oldest deadline first.
    Future<List<int>> resolvedNumbers() async => [
      for (final row in await writer.execute(
        'SELECT substr(id, 8)::int FROM public.beacon_forward_edge '
        "WHERE beacon_id = '$_beaconId' AND contact_resolved_at IS NOT NULL "
        'ORDER BY 1',
      ))
        row.single! as int,
    ];

    Future<void> expectNoTrustWork() async {
      expect(
        recorder.statements.where((s) => s.sql.contains('trust_project_pair')),
        isEmpty,
        reason: 'The sweep projects no pair',
      );
      final evidence = await writer.execute(
        'SELECT kind, source_key FROM public.trust_evidence',
      );
      expect(evidence, isEmpty, reason: 'The sweep records no evidence');
    }

    if (reachable) {
      setUpAll(() async {
        session = await setUpDisposablePgWriter(target: target);
        writer = session.writer;
        database = openDisposablePgDatabase(target);
      });

      setUp(() {
        recorder = TransactionStatementRecorder.executing(
          PgDatabase.opened(writer, enableMigrations: false),
        );
        recordedDatabase = TenturaDb.forTest(database: recorder);
      });

      setUp(() async {
        await writer.execute('''
TRUNCATE TABLE
  public.trust_evidence,
  public.beacon_forward_edge,
  public.inbox_item,
  public.beacon,
  public."user"
CASCADE
''');
        await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT 'Udrain0' || lpad(n::text, 5, '0'), 'peer', 'key-' || n
FROM generate_series(0, $_due - 1) n
''');
        await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$_senderId', 'sender', 'key-sender')
''');
        await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('$_beaconId', '$_senderId', 'Drain beacon', 'desc', 0)
''');
        await writer.execute('''
INSERT INTO public.beacon_forward_edge (
  id, beacon_id, sender_id, recipient_id, note
)
SELECT 'Edrain0' || lpad(n::text, 5, '0'), '$_beaconId', '$_senderId',
       'Udrain0' || lpad(n::text, 5, '0'), ''
FROM generate_series(0, $_due - 1) n
''');
        // Edge n is overdue by (due - n) minutes: edge 0 is the oldest.
        await writer.execute('''
UPDATE public.beacon_forward_edge
SET contact_deadline_at =
  now() - interval '10 days' + (substr(id, 8)::int) * interval '1 minute'
WHERE beacon_id = '$_beaconId'
''');
      });

      tearDownAll(() async {
        await tearDownDisposablePgWriter(session: session, drift: database);
      });
    }

    test(
      'one run classifies each of more than 200 due contacts on its own',
      () async {
        // Of every three recipients one opened this Request, one opened
        // another Request instead and one opened nothing.
        await expectOpeningTimeKept(writer);
        await writer.execute('''
UPDATE public.beacon_forward_edge SET created_at = now() - interval '19 days'
''');
        await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('Udrain0other0', 'other sender', 'key-other')
''');
        await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('Bdrain0other0', 'Udrain0other0', 'Other beacon', 'desc', 0)
''');
        await writer.execute('''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, created_at)
SELECT 'Bdrain0other0', 'Udrain0other0', recipient_id,
       now() - interval '20 days'
FROM public.beacon_forward_edge
WHERE beacon_id = '$_beaconId' AND substr(id, 8)::int % 3 = 1
''');
        await writer.execute('''
UPDATE public.beacon_forward_edge SET contact_resolved_at = now()
WHERE beacon_id = 'Bdrain0other0'
''');
        await writer.execute('''
INSERT INTO public.beacon_field_seen (user_id, beacon_id, opened_at)
SELECT recipient_id,
       CASE substr(id, 8)::int % 3
         WHEN 0 THEN '$_beaconId' ELSE 'Bdrain0other0' END,
       contact_deadline_at - interval '1 day'
FROM public.beacon_forward_edge
WHERE beacon_id = '$_beaconId' AND substr(id, 8)::int % 3 < 2
''');

        await sweepWith(
          Env(
            environment: Environment.test,
            printEnv: false,
            contactResolutionBatchSize: 200,
            contactResolutionRunRowBudget: 1000,
            contactResolutionRunTimeBudget: const Duration(minutes: 5),
          ),
        ).runDue();

        expect(await unresolved(), 0);
        expect(await outcomes(), {
          outcomeOpenedSilent: _due ~/ 3,
          outcomePassedOver: _due ~/ 3,
          outcomeNoEvidence: _due ~/ 3,
        });
        final misplaced = await writer.execute('''
SELECT id, contact_outcome FROM public.beacon_forward_edge
WHERE beacon_id = '$_beaconId'
  AND contact_outcome <> 6 + substr(id, 8)::int % 3
''');
        expect(misplaced, isEmpty);
        await expectNoTrustWork();
        expectBoundedTransactions(recorder, minimumCommittedBatches: 3);
      },
      skip: skipReason,
    );

    test(
      'a chunk claims at most its limit when the statistics say the table is '
      'empty',
      () async {
        expect(await unresolved(), _due);
        // The state autovacuum leaves after running while the table held no
        // live rows (captured in the 7ri7 flake): pages but zero tuples. The
        // planner then puts the target table on the outer side of a nested
        // loop and rescans the claim once per row.
        await writer.execute('''
UPDATE pg_catalog.pg_class
SET reltuples = 0,
    relpages = (pg_relation_size(oid) / current_setting('block_size')::int)::int
WHERE oid = 'public.beacon_forward_edge'::regclass
''');

        await sweepWith(
          Env(
            environment: Environment.test,
            printEnv: false,
            contactResolutionBatchSize: 40,
            contactResolutionRunRowBudget: 100,
            contactResolutionRunTimeBudget: const Duration(minutes: 5),
          ),
        ).runDue();

        expect(await unresolved(), _due - 100);
        expect(await outcomes(), {outcomeNoEvidence: 100});
        await expectNoTrustWork();
      },
      skip: skipReason,
    );

    test(
      'a run stopped by its row budget resolves exactly the oldest contacts; '
      'bounded further runs finish the rest',
      () async {
        final env = Env(
          environment: Environment.test,
          printEnv: false,
          contactResolutionBatchSize: 40,
          contactResolutionRunRowBudget: 100,
        );

        await sweepWith(env).runDue();

        expect(await outcomes(), {outcomeNoEvidence: 100});
        expectBoundedTransactions(recorder, minimumCommittedBatches: 3);
        expect(
          await resolvedNumbers(),
          [for (var n = 0; n < 100; n++) n],
          reason: 'Chunks must be claimed oldest deadline first',
        );

        // ceil(450 / 100) = 5 runs in total.
        for (var run = 2; run <= 5; run++) {
          await sweepWith(env).runDue();
        }
        expectBoundedTransactions(recorder);
        expect(await unresolved(), 0);
        expect(await outcomes(), {outcomeNoEvidence: _due});
        await expectNoTrustWork();
      },
      skip: skipReason,
    );

    test(
      'a failing chunk is rolled back whole; the next run finishes the rest '
      'and a further run changes nothing',
      () async {
        final env = Env(
          environment: Environment.test,
          printEnv: false,
          contactResolutionBatchSize: 40,
          contactResolutionRunRowBudget: 1000,
          contactResolutionRunTimeBudget: const Duration(minutes: 5),
        );
        Future<List<List<Object?>>> contacts() async => [
          for (final row in await writer.execute(
            'SELECT id, contact_outcome, contact_resolved_at '
            'FROM public.beacon_forward_edge ORDER BY id',
          ))
            row.toList(),
        ];
        // The second chunk holds contacts 40 to 79.
        await writer.execute(r'''
CREATE FUNCTION public.test_refuse_contact() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'contact cannot be written'; END
$$
''');
        await writer.execute('''
CREATE TRIGGER test_refuse_contact BEFORE UPDATE ON public.beacon_forward_edge
FOR EACH ROW WHEN (NEW.id = 'Edrain000050')
EXECUTE FUNCTION public.test_refuse_contact()
''');
        addTearDown(
          () => writer.execute(
            'DROP FUNCTION IF EXISTS public.test_refuse_contact() CASCADE',
          ),
        );

        await sweepWith(env).runDue();

        final firstChunk = [for (var n = 0; n < 40; n++) n];
        expect(await resolvedNumbers(), firstChunk);
        expect(await outcomes(), {outcomeNoEvidence: 40});
        final committed = (await contacts()).take(40).toList();

        await writer.execute(
          'DROP TRIGGER test_refuse_contact ON public.beacon_forward_edge',
        );
        await sweepWith(env).runDue();

        expect(await outcomes(), {outcomeNoEvidence: _due});
        final finished = await contacts();
        expect(finished.take(40), committed);

        await sweepWith(env).runDue();

        expect(await contacts(), finished);
        await expectNoTrustWork();
      },
      skip: skipReason,
    );
  });
}
