@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/main_db_scope_admission.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/constellation_anchor_repository.dart';
import 'package:tentura_server/data/repository/constellation_field_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/session_repository.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/entity/gql_public/mutual_score_record.dart';
import 'package:tentura_server/domain/entity/gql_public/user_public_record.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_wait.dart';

const _viewer = 'Udbcontract1';
const _context = 'main-db-contention';
const _slots = 4;
const _maxWaiting = 32;
const _burstOffered = 512;
const _burstPayloadBytes = 256 * 1024;
const _burstRssBudget = _burstOffered * _burstPayloadBytes;
const _interactiveObservation = Duration(milliseconds: 500);
const _fullObservation = Duration(milliseconds: 1300);

const _burstDatabaseEnv = 'TENTURA_CONTENTION_BURST_SUBPROCESS_DB';
const _burstWorkerTest = 'measured database burst';

Future<void> main() async {
  final burstDatabase = Platform.environment[_burstDatabaseEnv];
  if (burstDatabase != null) {
    test(_burstWorkerTest, () async {
      final env = _contentionTarget(databaseName: burstDatabase).databaseEnv;
      final writer = await Connection.open(
        env.pgEndpoint,
        settings: env.pgEndpointSettings,
      );
      final harness = _Harness(env, writer);
      try {
        await _checkMixedBurst(harness);
      } finally {
        try {
          await harness.close();
        } finally {
          await writer.close();
        }
      }
    });
    return;
  }

  group('Main database scope ownership', () {
    test('configured concurrency does not require a transaction spike', () {
      final env = Env(
        environment: Environment.test,
        printEnv: false,
        maxConnectionCount: _slots,
      );
      expect(env.pgPoolSettings.maxConnectionCount, _slots);
    });

    test('scoped executors retire the pinning shim and spike selector', () {
      final database = File(
        'lib/data/database/tentura_db.dart',
      ).readAsStringSync();
      final declarations = RegExp(
        r'\bclass\s+(_PinnedPoolSession|_TransactionPinnedPgDatabase|'
        r'_TransactionPinnedDelegate|_PinnedTransactionDelegate)\b',
      );
      final productionSources = Directory('lib/data/database')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => _isSource(file.path));
      expect(
        [
          for (final file in productionSources)
            if (declarations.hasMatch(file.readAsStringSync())) file.path,
        ],
        isEmpty,
        reason: 'Each scope must own its executor and connection lease.',
      );
      expect(
        RegExp(
          r'@override\s+Future<[^>]+>\s+transaction<[^>]+>\s*\(',
        ).hasMatch(database),
        isFalse,
        reason: 'Drift must own BEGIN, SAVEPOINT, COMMIT, and ROLLBACK.',
      );
      expect(
        RegExp(
          r'^\s*@(?:singleton|Singleton)\b',
          multiLine: true,
        ).hasMatch(database),
        isFalse,
        reason: 'Independent requests must not share a singleton executor.',
      );
      expect(
        File('lib/env.dart').readAsStringSync(),
        isNot(
          matches(
            r'\b(?:driftTransactionPinnedPoolEnabled|'
            r'DRIFT_TRANSACTION_PINNED_POOL_ENABLED)\b',
          ),
        ),
        reason:
            'The completed scope migration must remove the experimental '
            'selector, including its constructor argument and public field.',
      );
    });
  });

  final target = _contentionTarget();
  final unavailable = await pgSkipReason(target);
  late DisposablePgWriterSession session;
  late _Harness harness;

  group(
    'Shared main database admission under contention',
    () {
      setUpAll(() async {
        session = await setUpDisposablePgWriter(target: target);
        await session.writer.execute('''
        INSERT INTO public."user"
          (id, display_name, public_key, created_at, updated_at)
        VALUES ('$_viewer', '$_viewer', 'pk-$_viewer', now(), now())
      ''');
        await session.writer.execute('''
        CREATE TABLE public.main_scope_contract_probe (
          job integer PRIMARY KEY,
          actor text NOT NULL,
          backend_pid integer NOT NULL
        )
      ''');
      });

      tearDownAll(() async {
        await session.writer.close();
        await target.drop();
      });

      setUp(() async {
        await session.writer.execute(
          'TRUNCATE public.main_scope_contract_probe',
        );
        // This suite measures DB ownership, not MeritRank. An authoritative
        // empty visible set avoids RPCs while exercising the real FULL reader.
        await session.writer.execute('''
        INSERT INTO public.person_visible_set_cache
          (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
        SELECT '$_viewer', '$_context', e.epoch, g.generation, ARRAY[]::text[]
        FROM public.mr_publish_epoch e
        CROSS JOIN public.visibility_trust_generation g
        WHERE e.id AND g.id
        ON CONFLICT (viewer_id, ctx) DO UPDATE SET
          mr_epoch = EXCLUDED.mr_epoch,
          trust_gen = EXCLUDED.trust_gen,
          peer_ids = EXCLUDED.peer_ids
      ''');
        harness = _Harness(target.databaseEnv, session.writer);
      });

      tearDown(() => harness.close());

      test(
        'FULL and an anchor mutation overlap on different backends while '
        'nested savepoints survive connection aging',
        () async {
          final entered = Completer<void>();
          final aged = Completer<void>();
          final releaseFull = Completer<void>();
          _Probe? before;
          _Probe? after;
          _Outcome? mutation;
          final full = _observe(
            harness.full((database) async {
              before = await _probe(database);
              entered.complete();
              await Future<void>.delayed(const Duration(milliseconds: 2500));
              await database.transaction(() async {
                after = await _probe(database);
              }, requireNew: true);
              aged.complete();
              await releaseFull.future;
            }),
          );
          var overlapped = false;
          var activeMainConnections = 0;
          try {
            await entered.future.timeout(kStableStateWait);
            await aged.future.timeout(kStableStateWait);
            mutation = _observe(harness.shortMutation());
            overlapped = await _completesWithin(
              mutation.done,
              _interactiveObservation,
            );
            activeMainConnections = harness.mainEnv.liveConnections.length;
          } finally {
            _release(releaseFull);
            await _drain([full, ?mutation]);
          }
          _expectSuccess(full);
          _expectSuccess(mutation);
          expect(overlapped, isTrue);
          expect(activeMainConnections, inInclusiveRange(2, _slots));
          expect(
            after,
            before,
            reason:
                'Aged connections must preserve transaction and backend '
                'ownership without a 25P01 SAVEPOINT failure.',
          );
          final anchorRows = await session.writer.execute('''
          SELECT revision FROM public.constellation_anchor_cursor
          WHERE viewer_id = '$_viewer'
        ''');
          expect(anchorRows, hasLength(1));
        },
        tags: ['timing'],
      );

      test(
        'a mixed FULL and mutation burst has bounded waiting and RSS, '
        'fast retry refusals, and stable auth latency',
        () => _runIsolatedBurst(target),
        tags: ['timing'],
      );

      test(
        'a database burst stays within its memory budget alongside five '
        'PostgreSQL workers',
        () async {
          const peerCount = 5;
          final ready = ReceivePort();
          final exited = ReceivePort();
          final peers = <Isolate>[];
          final stopPorts = <SendPort>[];
          try {
            final baselineRss = ProcessInfo.currentRss;
            for (var index = 0; index < peerCount; index++) {
              peers.add(
                await Isolate.spawn(
                  _runPeerPostgresWorkload,
                  (
                    endpoint: target.databaseEnv.pgEndpoint,
                    ready: ready.sendPort,
                  ),
                  onExit: exited.sendPort,
                ),
              );
            }
            await ready
                .cast<SendPort>()
                .take(peerCount)
                .forEach(stopPorts.add)
                .timeout(kStableStateWait);
            expect(
              ProcessInfo.currentRss - baselineRss,
              greaterThan(_burstRssBudget),
              reason: 'The peer workloads must reproduce shared RSS pressure.',
            );
            // The five peer transactions and their buffers stay live until
            // the measured burst reports its own process's budget result.
            await _runIsolatedBurst(target);
          } finally {
            try {
              if (stopPorts.length == peers.length) {
                for (final stop in stopPorts) {
                  stop.send(null);
                }
                if (peers.isNotEmpty) {
                  await exited
                      .take(peers.length)
                      .drain<void>()
                      .timeout(kStableStateWait);
                }
              }
            } finally {
              for (final peer in peers) {
                peer.kill(priority: Isolate.immediate);
              }
              ready.close();
              exited.close();
            }
          }
        },
        tags: ['timing'],
      );

      test(
        'expired interactive and FULL scopes are refused before release '
        'and never execute SQL afterward',
        () async {
          final held = await harness.holdSlots();
          var fullStarted = false;
          final mutation = _observe(
            harness.payloadMutation(1001, Uint8List(1)),
          );
          final full = _observe(
            harness.full((_) async => fullStarted = true),
          );
          var interactiveExpired = false;
          var fullExpired = false;
          var queuedAfterExpiry = -1;
          try {
            await Future<void>.delayed(_interactiveObservation);
            interactiveExpired = _isRefused(mutation);
            await Future<void>.delayed(
              _fullObservation - _interactiveObservation,
            );
            fullExpired = _isRefused(full);
            queuedAfterExpiry = harness.pool.admission.queued;
          } finally {
            held.releaseAll();
            await _drain([...held.outcomes, mutation, full]);
          }
          expect(
            interactiveExpired,
            isTrue,
            reason: 'Interactive budget: 250 ms.',
          );
          expect(fullExpired, isTrue, reason: 'FULL budget: about one second.');
          expect(queuedAfterExpiry, 0);
          expect(harness.executedMutations, 0);
          expect(fullStarted, isFalse);
          expect(
            await session.writer.execute(
              'SELECT job FROM public.main_scope_contract_probe',
            ),
            isEmpty,
          );
        },
        tags: ['timing'],
      );

      test('one actor cannot monopolize the shared waiting budget', () async {
        // Freeze both the elapsed clock and deadline callbacks. Real database
        // I/O still runs normally; only admission time is controlled here.
        final timers = <_HeldTimer>[];
        await harness.close();
        harness = _Harness(
          target.databaseEnv,
          session.writer,
          admission: MainDbScopeAdmission(
            maxConcurrent: _slots,
            clock: Stopwatch(),
            createTimer: (duration, callback) {
              expect(duration, const Duration(milliseconds: 250));
              final timer = _HeldTimer();
              timers.add(timer);
              return timer;
            },
          ),
        );
        final held = await harness.holdSlots();
        final flood = [
          for (var index = 0; index < 16; index++)
            _observe(harness.write(index, 'flooding-actor')),
        ];
        final otherActor = _observe(harness.write(1000, 'other-actor'));
        try {
          // A microtask barrier observes immediate refusals without waiting for
          // a wall-clock deadline or releasing any connection holder.
          await Future<void>.microtask(() {});
          expect(
            flood.where(_isRetryLater),
            hasLength(12),
            reason: 'Per-actor admission must refuse exactly twelve writes.',
          );
          expect(harness.pool.admission.running, _slots);
          expect(
            harness.pool.admission.queued,
            5,
            reason: 'The other actor must have its own queued place.',
          );
          expect(otherActor.completed, isFalse);
        } finally {
          held.releaseAll();
          await _drain([...held.outcomes, ...flood, otherActor]);
        }
        _expectSuccess(otherActor);
        expect(
          await session.writer.execute(
            'SELECT actor FROM public.main_scope_contract_probe WHERE job = 1000',
          ),
          [
            equals(['other-actor']),
          ],
        );
        expect(timers.every((timer) => !timer.isActive), isTrue);
      });

      test(
        'visibility generation row contention preserves FULL, unrelated '
        'mutation, and auth capacity without losing generation increments',
        () async {
          final generationBefore = await harness.generation();
          final fullEntered = Completer<void>();
          final releaseFull = Completer<void>();
          final generationHeld = Completer<void>();
          final releaseGeneration = Completer<void>();
          final full = _observe(
            harness.full((database) async {
              await _probe(database);
              fullEntered.complete();
              await releaseFull.future;
            }),
          );
          _Outcome? holder;
          _Outcome? contender;
          _Outcome? shortMutation;
          var overlapped = false;
          var authLatency = Duration.zero;
          try {
            await fullEntered.future.timeout(kStableStateWait);
            holder = _observe(
              harness.mutations.run<void>(
                actorUserId: 'generation-holder',
                action: () async {
                  await harness.bumpGeneration();
                  generationHeld.complete();
                  await releaseGeneration.future;
                },
              ),
            );
            await generationHeld.future.timeout(kStableStateWait);
            final contenderPid = Completer<int>();
            contender = _observe(
              harness.mutations.run<void>(
                actorUserId: 'generation-contender',
                action: () async {
                  contenderPid.complete((await _probe(harness.writerDb)).pid);
                  await harness.bumpGeneration();
                },
              ),
            );
            await _waitForGenerationLock(
              session.writer,
              target.databaseName,
              await contenderPid.future.timeout(kStableStateWait),
            );
            shortMutation = _observe(harness.shortMutation());
            overlapped = await _completesWithin(
              shortMutation.done,
              _interactiveObservation,
            );
            final watch = Stopwatch()..start();
            expect(
              await harness.auth.findActiveByTokenHash('generation-contention'),
              isNull,
            );
            watch.stop();
            authLatency = watch.elapsed;
          } finally {
            _release(releaseGeneration);
            await _drain([
              ?holder,
              ?contender,
            ]);
            _release(releaseFull);
            await _drain([full, ?shortMutation]);
          }
          [full, holder, contender, shortMutation].forEach(_expectSuccess);
          expect(overlapped, isTrue);
          expect(authLatency, lessThan(_interactiveObservation));
          expect(await harness.generation(), generationBefore + 2);
          expect(
            harness.mainEnv.liveConnections.length,
            lessThanOrEqualTo(_slots),
          );
        },
        tags: ['timing'],
      );
    },
    tags: ['pg', 'multi-connection'],
    skip: unavailable ?? false,
  );
}

DisposablePgTarget _contentionTarget({String? databaseName}) =>
    DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_MAIN_DB_CONTENTION_CONTRACT_TEST_DB',
      defaultNamePrefix: 'tentura_test_main_db_contract',
      databaseNameOverride: databaseName,
    );

Future<void> _runIsolatedBurst(DisposablePgTarget target) async {
  // RSS includes all isolates in a VM. Run the measured workload in its own
  // process, connected to the disposable database prepared by this suite.
  final process = await Process.start(
    Platform.resolvedExecutable,
    [
      'test',
      '--reporter=expanded',
      '--plain-name=$_burstWorkerTest',
      'test/data/database/main_db_scope_contention_contract_test.dart',
    ],
    environment: {_burstDatabaseEnv: target.databaseName},
  );
  try {
    final (status, output, errors) = await (
      process.exitCode,
      utf8.decoder.bind(process.stdout).join(),
      utf8.decoder.bind(process.stderr).join(),
    ).wait.timeout(const Duration(minutes: 1));
    expect(status, 0, reason: '$output\n$errors');
  } finally {
    process.kill(ProcessSignal.sigkill);
  }
}

Future<void> _checkMixedBurst(_Harness harness) async {
  final warmup = Stopwatch()..start();
  expect(await harness.auth.findActiveByTokenHash('warmup'), isNull);
  warmup.stop();
  final held = await harness.holdSlots();
  final outcomes = <_Outcome>[];
  final baselineRss = ProcessInfo.currentRss;
  var peakRss = baselineRss;
  var peakQueued = 0;
  var refused = 0;
  var waiting = _burstOffered;
  var connections = 0;
  var worstAuth = Duration.zero;
  final payloads = <WeakReference<Uint8List>>[];
  try {
    for (var index = 0; index < _burstOffered; index++) {
      outcomes.add(
        _observe(
          index % 16 == 0
              ? harness.full((_) async {})
              : harness.payloadMutation(
                  index,
                  _trackedPayload(payloads, _burstPayloadBytes, index),
                ),
        ),
      );
      final queued = harness.pool.admission.queued;
      if (queued > peakQueued) peakQueued = queued;
      if (index % 8 == 7) {
        await Future<void>.delayed(Duration.zero);
        final rss = ProcessInfo.currentRss;
        if (rss > peakRss) peakRss = rss;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    refused = outcomes.where(_isRefused).length;
    waiting = outcomes.where((outcome) => !outcome.completed).length;
    connections = harness.mainEnv.liveConnections.length;
    for (var index = 0; index < 16; index++) {
      final watch = Stopwatch()..start();
      expect(
        await harness.auth.findActiveByTokenHash('burst-$index'),
        isNull,
      );
      watch.stop();
      if (watch.elapsed > worstAuth) worstAuth = watch.elapsed;
    }
  } finally {
    held.releaseAll();
    await _drain([...held.outcomes, ...outcomes]);
  }
  expect(peakQueued, lessThanOrEqualTo(_maxWaiting));
  expect(waiting, lessThanOrEqualTo(_maxWaiting));
  expect(refused, greaterThanOrEqualTo(_burstOffered - _maxWaiting));
  expect(connections, _slots);
  expect(harness.executedMutations, lessThanOrEqualTo(_maxWaiting));
  // Retention is checked on the payloads themselves: RSS cannot tell
  // a kept payload from garbage the GC has not reached yet, and the
  // peak below swung from ~30 MiB locally to 68 MiB on a CI runner.
  expect(
    await _stillReachable(payloads),
    0,
    reason: 'Refused work must release the burst of request payloads.',
  );
  // Peak RSS includes uncollected garbage, so it is only bounded by
  // the burst itself: a burst whose payloads were all kept alive at
  // once would reach it.
  expect(
    peakRss - baselineRss,
    lessThan(_burstRssBudget),
    reason: 'The burst must never be resident all at once.',
  );
  expect(worstAuth, lessThan(warmup.elapsed + _interactiveObservation));
  for (final outcome in outcomes.where((item) => item.error != null)) {
    expect(_isRefused(outcome), isTrue, reason: '${outcome.error}');
  }
}

Future<void> _runPeerPostgresWorkload(
  ({Endpoint endpoint, SendPort ready}) peer,
) async {
  final connection = await Connection.open(
    peer.endpoint,
    settings: const ConnectionSettings(
      sslMode: SslMode.disable,
      connectTimeout: Duration(seconds: 5),
      queryTimeout: Duration(seconds: 5),
    ),
  );
  final stop = ReceivePort();
  try {
    await connection.runTx((session) async {
      await session.execute('SELECT pg_backend_pid()');
      const bytes = 48 * 1024 * 1024;
      final resident = Uint8List(bytes)..fillRange(0, bytes, 1);
      peer.ready.send(stop.sendPort);
      await stop.first.timeout(kStableStateWait);
      // Use the buffer again so it stays reachable until sampling ends.
      await session.execute(
        r'SELECT $1::integer',
        parameters: [resident.last],
      );
    });
  } finally {
    stop.close();
    await connection.close();
  }
}

typedef _Probe = ({int pid, String transactionStart});

Future<_Probe> _probe(TenturaDb database) async {
  final row = await database
      .customSelect('SELECT pg_backend_pid() AS pid, now()::text AS tx_start')
      .getSingle();
  return (
    pid: row.read<int>('pid'),
    transactionStart: row.read<String>('tx_start'),
  );
}

Future<void> _waitForGenerationLock(
  Connection writer,
  String databaseName,
  int pid,
) async {
  final deadline = DateTime.now().add(kStableStateWait);
  while (DateTime.now().isBefore(deadline)) {
    final rows = await writer.execute(
      Sql.named('''
        SELECT 1 FROM pg_stat_activity
        WHERE datname = @database AND pid = @pid
          AND state = 'active' AND wait_event_type = 'Lock'
          AND query LIKE '%visibility_trust_generation%'
      '''),
      parameters: {'database': databaseName, 'pid': pid},
    );
    if (rows.isNotEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('The generation contender never reached its PostgreSQL row-lock wait');
}

final class _Harness {
  _Harness(Env postgres, this.writer, {MainDbScopeAdmission? admission})
    : mainEnv = _PoolEnv(postgres, _slots),
      authEnv = _PoolEnv(postgres, 1) {
    pool = admission == null
        ? MainDbPool(mainEnv)
        : MainDbPool.withAdmission(mainEnv, admission);
    readerDb = TenturaDb.scoped(pool);
    writerDb = TenturaDb.scoped(pool);
    anchorDb = TenturaDb.scoped(pool);
    authDb = TenturaDb.auth(authEnv);
    mutations = MutatingUnitOfWork(writerDb);
    anchors = ConstellationAnchorRepository(anchorDb);
    auth = SessionRepository(authDb);
  }

  final Connection writer;
  final _PoolEnv mainEnv;
  final _PoolEnv authEnv;
  late final MainDbPool pool;
  late final TenturaDb readerDb;
  late final TenturaDb writerDb;
  late final TenturaDb anchorDb;
  late final TenturaDb authDb;
  late final MutatingUnitOfWork mutations;
  late final ConstellationAnchorRepository anchors;
  late final SessionRepository auth;
  int executedMutations = 0;

  Future<ConstellationFieldSnapshot> full(
    Future<void> Function(TenturaDb) probe,
  ) =>
      ConstellationFieldRepository(
        readerDb,
        const _EmptyProfiles(),
        snapshotOpenProbe: probe,
      ).readSnapshot(
        viewerId: _viewer,
        context: _context,
        params: (
          filters: ConstellationFieldMembershipFilters.defaults,
          projection: ConstellationProjection.full,
        ),
      );

  Future<void> shortMutation() async {
    await anchors.applyBatch(viewerId: _viewer, ops: const []);
  }

  Future<void> write(int job, String actor) => mutations.run<void>(
    actorUserId: actor,
    action: () => writerDb.customStatement(
      r'INSERT INTO public.main_scope_contract_probe VALUES ($1, $2, pg_backend_pid())',
      [job, actor],
    ),
  );

  Future<void> payloadMutation(
    int job,
    Uint8List payload,
  ) => mutations.run<void>(
    actorUserId: 'burst-$job',
    action: () async {
      executedMutations++;
      await writerDb.customStatement(
        r'INSERT INTO public.main_scope_contract_probe VALUES ($1, $2, pg_backend_pid())',
        [job, '${payload.first}'],
      );
    },
  );

  Future<void> bumpGeneration() => writerDb.customStatement(
    'UPDATE public.visibility_trust_generation '
    'SET generation = generation + 1 WHERE id = true',
  );

  Future<int> generation() async =>
      (await writer.execute(
            'SELECT generation FROM public.visibility_trust_generation WHERE id = true',
          )).single.single!
          as int;

  Future<_HeldSlots> holdSlots() async {
    final releases = [
      for (var index = 0; index < _slots; index++) Completer<void>(),
    ];
    final entered = [
      for (var index = 0; index < _slots; index++) Completer<void>(),
    ];
    final outcomes = [
      for (var index = 0; index < _slots; index++)
        _observe(
          mutations.run<void>(
            actorUserId: 'holder-$index',
            action: () async {
              await _probe(writerDb);
              entered[index].complete();
              await releases[index].future;
            },
          ),
        ),
    ];
    try {
      await Future.wait(
        entered.map((gate) => gate.future),
      ).timeout(kStableStateWait);
    } on Object {
      releases.forEach(_release);
      await _drain(outcomes);
      rethrow;
    }
    return _HeldSlots(releases, outcomes);
  }

  Future<void> close() async {
    await readerDb.close();
    await writerDb.close();
    await anchorDb.close();
    await authDb.close();
    await pool.close();
  }
}

final class _PoolEnv extends Env {
  _PoolEnv(Env postgres, this.connections)
    : super(
        environment: Environment.test,
        printEnv: false,
        isDebugModeOn: false,
        pgHost: postgres.pgHost,
        pgPort: postgres.pgPort,
        pgDatabase: postgres.pgDatabase,
        pgUsername: postgres.pgUsername,
        pgPassword: postgres.pgPassword,
        maxConnectionCount: connections,
        maxConnectionAge: 1,
      );

  final int connections;
  final _opened = <int, Connection>{};
  Map<int, Connection> get liveConnections => {
    for (final entry in _opened.entries)
      if (entry.value.isOpen) entry.key: entry.value,
  };

  @override
  // Keep the harness budget explicit; the portable test checks production
  // Env separately. onOpen records only this pool's sessions.
  // ignore: overridden_fields
  late final pgPoolSettings = PoolSettings(
    maxConnectionCount: connections,
    maxConnectionAge: const Duration(seconds: 1),
    maxSessionUse: const Duration(hours: 1),
    connectTimeout: const Duration(seconds: 5),
    sslMode: SslMode.disable,
    onOpen: (connection) async {
      await connection.execute('SET statement_timeout = 15000');
      final pid =
          (await connection.execute('SELECT pg_backend_pid()')).single.single!
              as int;
      _opened[pid] = connection;
    },
  );
}

final class _HeldSlots {
  const _HeldSlots(this.releases, this.outcomes);
  final List<Completer<void>> releases;
  final List<_Outcome> outcomes;
  void releaseAll() => releases.forEach(_release);
}

final class _Outcome {
  late Future<void> done;
  Object? error;
  StackTrace? stackTrace;
  bool completed = false;
}

_Outcome _observe(Future<Object?> future) {
  final outcome = _Outcome();
  outcome.done = future.then<void>(
    (_) => outcome.completed = true,
    onError: (Object error, StackTrace stackTrace) {
      outcome
        ..error = error
        ..stackTrace = stackTrace
        ..completed = true;
    },
  );
  return outcome;
}

Uint8List _trackedPayload(
  List<WeakReference<Uint8List>> tracked,
  int bytes,
  int index,
) {
  final payload = Uint8List(bytes)..fillRange(0, bytes, index % 255);
  tracked.add(WeakReference(payload));
  return payload;
}

/// Counts [tracked] payloads that stay reachable while garbage is allocated
/// until the VM has run full collections (Dart has no explicit GC call).
Future<int> _stillReachable(List<WeakReference<Uint8List>> tracked) async {
  var alive = tracked.length;
  for (var round = 0; round < 20 && alive > 0; round++) {
    for (var index = 0; index < 16; index++) {
      Uint8List(4 << 20)[index] = index;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
    alive = tracked.where((payload) => payload.target != null).length;
  }
  return alive;
}

bool _isRefused(_Outcome outcome) =>
    outcome.completed &&
    (outcome.error is RateLimitedException ||
        outcome.error is ConstellationException &&
            (outcome.error! as ConstellationException).code
                is ConstellationExceptionCodes &&
            ((outcome.error! as ConstellationException).code
                        as ConstellationExceptionCodes)
                    .exceptionCode ==
                ConstellationExceptionCode.retryLater);

void _expectSuccess(_Outcome outcome) {
  if (outcome.error != null) {
    Error.throwWithStackTrace(outcome.error!, outcome.stackTrace!);
  }
  expect(outcome.completed, isTrue);
}

Future<void> _drain(Iterable<_Outcome> outcomes) => Future.wait(
  outcomes.map((outcome) => outcome.done),
).timeout(kCompletionWait);

Future<bool> _completesWithin(Future<void> future, Duration budget) =>
    Future.any([
      future.then((_) => true),
      Future<bool>.delayed(budget, () => false),
    ]);

void _release(Completer<void> gate) {
  if (!gate.isCompleted) gate.complete();
}

bool _isSource(String path) =>
    path.endsWith('.dart') &&
    ![
      '.g.dart',
      '.freezed.dart',
      '.gr.dart',
      '.config.dart',
      '.schema.dart',
    ].any(path.endsWith);

final class _EmptyProfiles implements UserProfileBatchLookup {
  const _EmptyProfiles();

  @override
  Future<Map<String, ConstellationPeerRecord>> constellationProfilesByIds(
    Iterable<String> ids,
  ) async => {};

  @override
  Future<Map<String, UserEntity>> userEntitiesByIds(
    Iterable<String> ids,
  ) async => {};

  @override
  Future<Map<String, UserPublicRecord>> userPublicRecordsByIds({
    required Iterable<String> ids,
    required Set<String> reciprocalPeerIds,
    Set<String> trustsViewerPeerIds = const {},
    Set<String> viewerTrustsPeerIds = const {},
    Map<String, MutualScoreRecord> scoresByPeerId = const {},
  }) async => {};
}

// Admission deadlines remain pending until cancellation on start/close. This
// test never advances admission time; pool and PostgreSQL timers stay real.
final class _HeldTimer implements Timer {
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() => _active = false;
}

bool _isRetryLater(_Outcome outcome) =>
    outcome.completed &&
    switch (outcome.error) {
      ConstellationException(
        code: ConstellationExceptionCodes(
          exceptionCode: ConstellationExceptionCode.retryLater,
        ),
      ) =>
        true,
      _ => false,
    };
