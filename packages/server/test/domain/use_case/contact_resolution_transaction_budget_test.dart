import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:test/test.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/trust_ledger_repository.dart';
import 'package:tentura_server/env.dart';

import '../../support/contact_resolution_fixture.dart';
import '../../support/transaction_statement_recorder.dart';

void main() {
  group('Contact resolution transaction budgets', () {
    /// Sweeps a backlog of [due] contacts in one chunk of at most 200.
    /// They end as [outcome]; each is from a sender of its own when
    /// [manySenders].
    Future<TransactionStatementRecorder> sweepOver(
      int due, {
      int outcome = 8,
      bool manySenders = false,
    }) async {
      var remaining = due;
      final recorder = TransactionStatementRecorder(
        select: (sql, arguments) {
          if (!isContactClaim(sql)) return [];
          // Claimed contacts leave the backlog.
          final claimed = remaining;
          remaining = 0;
          return List.generate(
            claimed,
            (index) => {
              'id': 'forward-$index',
              'beacon_id': 'beacon-$index',
              'sender_id': manySenders ? 'sender-$index' : 'sender',
              'recipient_id': 'recipient-$index',
              'contact_outcome': outcome,
            },
          );
        },
      );
      final database = TenturaDb.forTest(database: recorder);
      addTearDown(database.close);
      await buildContactResolutionSweep(
        unitOfWork: MutatingUnitOfWork(database),
        forwardEdgeRepository: ForwardEdgeRepository(database),
        trustLedger: TrustLedgerRepository(database),
        env: Env(
          environment: Environment.test,
          printEnv: false,
          contactResolutionBatchSize: 200,
        ),
        logger: Logger('ContactResolutionTransactionBudgetTest'),
      ).runDue();
      expect(remaining, 0, reason: 'The sweep must claim the backlog');
      return recorder;
    }

    test('a full chunk is resolved without evidence or projection', () async {
      final recorder = await sweepOver(200);

      expect(
        recorder.statements.where((s) => mutatesTable(s.sql, 'trust_evidence')),
        isEmpty,
        reason: 'An unanswered contact is no trust evidence',
      );
      expect(
        recorder.statements.where((s) => s.sql.contains('trust_project_pair')),
        isEmpty,
        reason: 'Nothing changed that a projection could publish',
      );
      expect(
        recorder.statements
            .where((s) => mutatesTable(s.sql, 'beacon_forward_edge'))
            .map((s) => s.transaction?.committed),
        everyElement(isTrue),
        reason: 'Outcomes are written inside the bounded chunk transaction',
      );
      expectBoundedTransactions(recorder);
    });

    for (final (name, outcome, manySenders) in [
      ('200 contacts take as many round trips as one', 8, false),
      (
        '200 opened and silent contacts of 200 senders take as many round '
            'trips as one',
        6,
        true,
      ),
    ]) {
      test(name, () async {
        Future<List<int>> roundTrips(int due) async => [
          for (final transaction in (await sweepOver(
            due,
            outcome: outcome,
            manySenders: manySenders,
          )).transactions)
            transaction.statements.length,
        ];

        final one = await roundTrips(1);
        // A full chunk may be followed by one empty claim.
        final full = await roundTrips(200);

        expect(one.first, greaterThan(0));
        expect(full.first, one.first);
        expect(full.length, lessThanOrEqualTo(one.length + 1));
      });
    }
  });
}
