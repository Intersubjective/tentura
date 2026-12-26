import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:test/test.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/trust_ledger_repository.dart';
import 'package:tentura_server/domain/use_case/contact_resolution_sweep_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/contact_resolution_fixture.dart';
import '../../support/transaction_statement_recorder.dart';

ContactResolutionSweepCase _sweepOver(
  TransactionStatementRecorder recorder,
  Env env,
) {
  final database = TenturaDb.forTest(database: recorder);
  addTearDown(database.close);
  return buildContactResolutionSweep(
    unitOfWork: MutatingUnitOfWork(database),
    forwardEdgeRepository: ForwardEdgeRepository(database),
    trustLedger: TrustLedgerRepository(database),
    env: env,
    logger: Logger('ContactResolutionChunkedDrainTest'),
  );
}

/// Serves the claim query like a table holding `due` overdue contacts: each
/// claim returns at most its LIMIT, oldest first, and removes those rows from
/// the backlog. The backlog survives across runs (and across recorders).
class _Backlog {
  _Backlog(this.remaining, {this.claimDelay = Duration.zero});

  int remaining;
  int issued = 0;
  final Duration claimDelay;
  final claimLimits = <int>[];
  final claimSql = <String>[];

  TransactionStatementRecorder recorder() => TransactionStatementRecorder(
    select: (sql, arguments) {
      if (!isContactClaim(sql)) return [];
      claimSql.add(sql);
      final limit = arguments.whereType<int>().first;
      claimLimits.add(limit);
      final take = remaining < limit ? remaining : limit;
      remaining -= take;
      return List.generate(take, (_) {
        final n = issued++;
        return {
          'id': 'forward-$n',
          'beacon_id': 'beacon-$n',
          'sender_id': 'sender',
          'recipient_id': 'recipient-$n',
          'contact_outcome': 8,
        };
      });
    },
    beforeStatement: (statement) async {
      if (claimDelay > Duration.zero && isContactClaim(statement.sql)) {
        await Future<void>.delayed(claimDelay);
      }
    },
  );
}

/// Resolving contacts only writes their outcomes.
void _expectNoTrustWork(TransactionStatementRecorder recorder) {
  expect(
    recorder.statements.where(
      (s) =>
          mutatesTable(s.sql, 'trust_evidence') ||
          s.sql.contains('trust_project_pair'),
    ),
    isEmpty,
    reason: 'The sweep records no evidence and projects no pair',
  );
}

void main() {
  group('Contact resolution backlog draining', () {
    test('one run resolves a backlog larger than a single chunk in bounded '
        'transactions', () async {
      final backlog = _Backlog(450);
      final recorder = backlog.recorder();
      final sweep = _sweepOver(
        recorder,
        Env(
          environment: Environment.test,
          printEnv: false,
          contactResolutionBatchSize: 50,
        ),
      );

      await sweep.runDue();

      expect(backlog.issued, 450);
      expect(backlog.remaining, 0);
      expect(backlog.claimLimits.take(9), everyElement(50));
      expect(backlog.claimLimits.length, lessThanOrEqualTo(10));
      expectBoundedTransactions(recorder, minimumCommittedBatches: 9);
      expect(
        recorder.transactions
            .where((t) => t.statements.any((s) => isContactClaim(s.sql)))
            .map(
              (t) => t.statements.where((s) => isContactClaim(s.sql)).length,
            ),
        everyElement(1),
        reason: 'Each chunk has a transaction of its own',
      );
      expect(
        recorder.transactions.take(9).map((t) => t.statements.length).toSet(),
        hasLength(1),
        reason: 'Every full chunk takes the same number of round trips',
      );
      _expectNoTrustWork(recorder);
    });

    test('every chunk is claimed oldest-deadline first, bounded and without '
        'waiting for held rows', () async {
      final backlog = _Backlog(240);
      final recorder = backlog.recorder();
      final sweep = _sweepOver(
        recorder,
        Env(
          environment: Environment.test,
          printEnv: false,
          contactResolutionBatchSize: 60,
        ),
      );

      await sweep.runDue();

      expect(backlog.claimSql, isNotEmpty);
      for (final sql in backlog.claimSql) {
        expect(
          sql,
          matches(
            RegExp(
              r'ORDER BY\s+\w+\.contact_deadline_at',
              caseSensitive: false,
            ),
          ),
          reason: 'Every chunk claim must keep the deterministic ordering',
        );
      }
      expect(backlog.claimSql, everyElement(matches(RegExp(r'LIMIT\s+\$\d'))));
      expect(backlog.claimLimits.take(4), everyElement(60));
      expect(backlog.issued, 240);
      _expectNoTrustWork(recorder);
    });

    test('a run never processes more rows than its row budget; later runs '
        'drain the rest', () async {
      final backlog = _Backlog(1000);
      final env = Env(
        environment: Environment.test,
        printEnv: false,
        contactResolutionBatchSize: 50,
        contactResolutionRunRowBudget: 120,
      );

      final first = backlog.recorder();
      await _sweepOver(first, env).runDue();

      expect(
        backlog.issued,
        120,
        reason: 'Budget is a cap: 50 + 50 + 20, not three full chunks',
      );
      expect(backlog.remaining, 880);
      expect(backlog.claimLimits, [50, 50, 20]);
      expectBoundedTransactions(first, minimumCommittedBatches: 3);
      _expectNoTrustWork(first);

      var runs = 1;
      while (backlog.remaining > 0 && runs < 9) {
        await _sweepOver(backlog.recorder(), env).runDue();
        runs++;
      }
      expect(
        backlog.remaining,
        0,
        reason: '1000 contacts at 120 per run need ceil(1000/120) = 9 runs',
      );
      expect(runs, 9);
    });

    test('a time budget spent during a chunk lets that chunk finish, then '
        'ends the run', () async {
      final backlog = _Backlog(
        1000,
        claimDelay: const Duration(milliseconds: 150),
      );
      final recorder = backlog.recorder();
      final sweep = _sweepOver(
        recorder,
        Env(
          environment: Environment.test,
          printEnv: false,
          contactResolutionBatchSize: 50,
          contactResolutionRunTimeBudget: const Duration(milliseconds: 100),
        ),
      );

      await sweep.runDue();

      expect(backlog.claimLimits, [
        50,
      ], reason: 'The first chunk outlives the budget; no second one starts');
      expect(
        backlog.issued,
        50,
        reason: 'The chunk in flight is resolved in full',
      );
      expect(backlog.remaining, 950);
      _expectNoTrustWork(recorder);
      expectBoundedTransactions(recorder);
    });

    test(
      'a time budget that is not spent does not cut the run short',
      () async {
        final backlog = _Backlog(
          150,
          claimDelay: const Duration(milliseconds: 20),
        );
        final recorder = backlog.recorder();
        final sweep = _sweepOver(
          recorder,
          Env(
            environment: Environment.test,
            printEnv: false,
            contactResolutionBatchSize: 50,
            contactResolutionRunTimeBudget: const Duration(minutes: 5),
          ),
        );

        await sweep.runDue();

        expect(backlog.remaining, 0);
        expect(backlog.issued, 150);
        _expectNoTrustWork(recorder);
      },
    );

    test('a run on an empty backlog claims once and writes nothing', () async {
      final backlog = _Backlog(0);
      final recorder = backlog.recorder();
      final sweep = _sweepOver(
        recorder,
        Env(environment: Environment.test, printEnv: false),
      );

      await sweep.runDue();

      expect(backlog.claimLimits, hasLength(1));
      _expectNoTrustWork(recorder);
    });
  });

  group('Contact resolution sweep configuration', () {
    test('defaults: 25-row chunks, sweep cadence shorter than one hour', () {
      final env = Env(environment: Environment.test, printEnv: false);

      expect(env.contactResolutionBatchSize, 25);
      expect(env.contactResolutionRunRowBudget, greaterThan(200));
      expect(env.contactResolutionRunTimeBudget, greaterThan(Duration.zero));
      expect(
        env.contactResolutionSweepInterval,
        lessThan(const Duration(hours: 1)),
      );
      expect(env.contactResolutionSweepInterval, greaterThan(Duration.zero));
    });

    test(
      'chunk size, budgets and cadence are read from process environment',
      () async {
        final result = await Process.run(
          Platform.resolvedExecutable,
          ['run', 'test/support/print_contact_resolution_env.dart'],
          environment: {
            'CONTACT_RESOLUTION_BATCH_SIZE': '37',
            'CONTACT_RESOLUTION_RUN_ROW_BUDGET': '411',
            'CONTACT_RESOLUTION_RUN_TIME_BUDGET_SECONDS': '9',
            'CONTACT_RESOLUTION_SWEEP_INTERVAL_MINUTES': '7',
          },
        );

        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(
          (result.stdout as String).trim().split('\n').last,
          'batch=37 rows=411 timeSeconds=9 intervalMinutes=7',
        );
      },
    );
  });
}
