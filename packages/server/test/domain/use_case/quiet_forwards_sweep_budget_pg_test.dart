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
import 'package:tentura_server/env.dart';

import '../../support/contact_resolution_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/forward_contact_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/transaction_statement_recorder.dart';

/// The largest chunk of contacts one sweep transaction takes.
const _chunk = 200;

/// The deadline sweep decides about questions and quiets for a whole chunk of
/// contacts in as many SQL round trips as for one.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_BUDGET_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_budget',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;

  setUpAll(() async => app = await QuietForwardsHarness.start(target));
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  /// Lets [senders] senders each wait for one last overdue answer, sweeps, and
  /// returns every round trip it made. Every sender then reaches the
  /// threshold.
  Future<TransactionStatementRecorder> sweepOver(int senders) async {
    await app.reset();
    await app.db.execute('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT 'Uquietmany' || n, 'Sender', 'many-' || n FROM generate_series(1, $senders) n
''');
    await app.db.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
SELECT 'Bquietmany' || n || 'x' || i, '$quietAuthor', 'Request', '', 0, now()
FROM generate_series(1, $senders) n, generate_series(1, 3) i
''');
    // Two misses two and three days ago, the third is due now.
    await app.db.execute('''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, created_at)
SELECT 'Fquietmany' || n || 'x' || i, 'Bquietmany' || n || 'x' || i,
  'Uquietmany' || n, '$quietViewer', now() - make_interval(days => i, hours => 2)
FROM generate_series(1, $senders) n, generate_series(1, 3) i
''');
    await app.db.execute('''
UPDATE public.beacon_forward_edge SET
  contact_deadline_at = created_at + interval '1 hour',
  contact_outcome = CASE WHEN id LIKE '%x1' THEN NULL ELSE $outcomeRemoved END,
  contact_resolved_at = CASE WHEN id LIKE '%x1' THEN NULL
    ELSE created_at + interval '1 hour' END
''');
    await app.db.execute('''
INSERT INTO public.beacon_field_seen (user_id, beacon_id, opened_at)
SELECT recipient_id, beacon_id, created_at + interval '1 minute'
FROM public.beacon_forward_edge WHERE id LIKE '%x1'
''');
    final recorder = TransactionStatementRecorder.executing(
      PgDatabase.opened(
        Pool<dynamic>.withEndpoints(
          [target.databaseEnv.pgEndpoint],
          settings: target.databaseEnv.pgPoolSettings,
        ),
        enableMigrations: false,
      ),
    );
    final db = TenturaDb.forTest(database: recorder);
    try {
      await buildContactResolutionSweep(
        unitOfWork: MutatingUnitOfWork(db),
        forwardEdgeRepository: ForwardEdgeRepository(db),
        trustLedger: TrustLedgerRepository(db),
        env: Env(
          environment: Environment.test,
          printEnv: false,
          contactResolutionBatchSize: _chunk,
        ),
        logger: Logger('QuietForwardsSweepBudgetPgTest'),
      ).runDue();
    } finally {
      await db.close();
    }
    final due = await app.db.execute(
      'SELECT DISTINCT contact_outcome FROM public.beacon_forward_edge '
      "WHERE id LIKE '%x1'",
    );
    expect(due.map((row) => row.single), [outcomeOpenedSilent]);
    final state = await app.state();
    expect(
      {for (final offer in state.offers) offer.sender},
      {for (var n = 1; n <= senders; n++) 'Uquietmany$n'},
      reason: 'each sender has three misses in a row now',
    );
    expect(state.offers, hasLength(senders));
    return recorder;
  }

  test('a full chunk of 200 contacts that each reach a threshold takes as many '
      'round trips as one contact', () async {
    List<int> perTransaction(TransactionStatementRecorder sweep) => [
      for (final transaction in sweep.transactions)
        transaction.statements.length,
    ];
    int outside(TransactionStatementRecorder sweep) =>
        sweep.statements.where((s) => s.transaction == null).length;

    final one = await sweepOver(1);
    final full = await sweepOver(_chunk);

    // A chunk is one transaction. Only after a full one the sweep has to look
    // whether there is more, and finds nothing.
    final [single] = perTransaction(one);
    final [chunk, ...rest] = perTransaction(full);
    expect(single, greaterThan(0));
    expect(chunk, single);
    expect(rest, hasLength(lessThanOrEqualTo(1)));
    expect(rest, everyElement(lessThanOrEqualTo(single)));
    expect(outside(full), outside(one));
    expectBoundedTransactions(one);
    expectBoundedTransactions(full);
  });
}
