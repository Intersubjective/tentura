@Tags(['pg', 'mr', 'multi-connection'])
library;

import 'dart:async';

import 'package:postgres/postgres.dart';
import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    show MainDbWorkKind, TenturaDb, driftRuntimeOptions;
import 'package:tentura_server/data/repository/constellation_field_repository.dart';
import 'package:tentura_server/data/repository/owner_graph_unit_of_work.dart';
import 'package:tentura_server/data/repository/user_availability_repository.dart';
import 'package:tentura_server/data/repository/user_profile_batch_lookup.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/request_context.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/owner_graph_contention.dart';
import '../../support/pg_test_public_keys.dart';

const _viewer = 'Ufsburst0001';
const _otherViewer = 'Ufsburst0002';
const _inviter = 'Ufsburst0003';
const _firstNewcomer = 'Ufsburst0004';
const _laterNewcomer = 'Ufsburst0005';
const _nextNewcomer = 'Ufsburst0006';
const _otherPeer = 'Ufsburst0007';
const _otherNewcomer = 'Ufsburst0008';
const _thirdViewer = 'Ufsburst0009';
const _thirdPeer = 'Ufsburst0010';
const _probeViewer = 'Ufsburst0011';
const _probePeer = 'Ufsburst0012';
const _tag = 'Tfsburst0001';
const _burstSize = 10;
const _interactiveDeadline = Duration(milliseconds: 250);
const _probeTimeout = Duration(milliseconds: 300);

typedef _Sighting = ({String peer, String text, DateTime? at});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FIELD_DEFERRED_SIGHTINGS_TEST_DB',
    defaultNamePrefix: 'tentura_test_field_deferred_sightings',
  );
  final skipReason = await pgSkipReason(target);
  if (skipReason != null) {
    test('Postgres unavailable', () {}, skip: skipReason);
    return;
  }

  late Connection writer;
  late OwnerGraphUnitOfWork ownerGraph;

  setUpAll(() async {
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    final session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    writer = session.writer;
    final holder = openDisposablePgDatabase(target);
    addTearDown(holder.close);
    ownerGraph = OwnerGraphUnitOfWork(holder);
  });

  const initialUsers = [
    _viewer,
    _otherViewer,
    _inviter,
    _firstNewcomer,
    _laterNewcomer,
    _nextNewcomer,
    _otherPeer,
    _otherNewcomer,
  ];

  Future<void> seedUsers(
    List<String> users, {
    String keyPrefix = 'fsburst',
  }) async {
    for (final (index, id) in users.indexed) {
      await writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key, created_at)
VALUES (@id, @id, @key, timestamptz '2026-01-01' + make_interval(days => @day))
'''),
        parameters: {
          'id': id,
          'key': pgTestPublicKey(keyPrefix, index + 1),
          'day': index,
        },
      );
    }
  }

  setUp(() async {
    await writer.execute('TRUNCATE public."user" CASCADE');
    await seedUsers(initialUsers);
  });

  TenturaDb openPool(int connections) {
    final (:db, env: _) = openMultiConnectionPgDatabase(
      target,
      connections: connections,
    );
    addTearDown(db.close);
    return db;
  }

  const probePoolSize = 3;

  Future<void> warmFieldProbe(
    TenturaDb db,
    ConstellationFieldRepository repository,
    String viewer,
  ) async {
    // Do this after the last vote: votes invalidate the visible-set cache
    // for every viewer. Fill the cache and finish any first-seen work before
    // leasing the whole pool.
    await _readField(repository, viewer);

    // Serial reads can reuse one backend. Warming only the sockets leaves
    // backend-local Field query setup on whichever session admission picks
    // for the timed read. Exercise the real read on every leased backend.
    final allLeased = Completer<void>();
    var leased = 0;
    await Future.wait([
      for (var i = 0; i < probePoolSize; i++)
        db.withConnectionScope(() async {
          if (++leased == probePoolSize) allLeased.complete();
          await allLeased.future.timeout(ownerGraphWriteLimit);
          await _readField(repository, viewer);
        }),
    ]);
  }

  Future<void> showPeer(String viewer, String peer) => writer.execute(
    Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@viewer, @peer, 1), (@peer, @viewer, 1)
'''),
    parameters: {'viewer': viewer, 'peer': peer},
  );

  Future<List<_Sighting>> firstSeenRows(String viewer) async => [
    for (final row in await writer.execute(
      Sql.named('''
SELECT peer_id, first_seen_at::text,
       CASE WHEN isfinite(first_seen_at) THEN first_seen_at END
FROM public.person_field_first_seen WHERE viewer_id = @viewer
ORDER BY peer_id
'''),
      parameters: {'viewer': viewer},
    ))
      (
        peer: row[0]! as String,
        text: row[1]! as String,
        at: row[2] as DateTime?,
      ),
  ];

  Future<List<_Sighting>> waitForFirstSeen(
    Set<String> peers, {
    String viewer = _viewer,
  }) async {
    final clock = Stopwatch()..start();
    do {
      final rows = await firstSeenRows(viewer).timeout(
        ownerGraphWriteLimit - clock.elapsed,
      );
      if (rows.map((row) => row.peer).toSet().containsAll(peers)) return rows;
      await Future<void>.delayed(const Duration(milliseconds: 15));
    } while (clock.elapsed < ownerGraphWriteLimit);
    fail('First-seen rows for $peers did not commit for $viewer');
  }

  Future<List<bool>> backfillMarkers() async => [
    for (final row in await writer.execute(
      Sql.named('''
SELECT backfill_pending FROM public.person_field_first_seen_init
WHERE viewer_id = @viewer
'''),
      parameters: {'viewer': _viewer},
    ))
      row.single! as bool,
  ];

  Future<int> waitingBackends([List<String> viewers = const [_viewer]]) async {
    final result = await writer.execute(
      Sql.named('''
WITH scope AS (
  SELECT hashtextextended('owner_graph:' || viewer_id, 4242) AS key
  FROM unnest(CAST(@viewers AS text[])) AS viewers(viewer_id)
)
SELECT count(DISTINCT pid)::int FROM pg_locks, scope
WHERE locktype = 'advisory' AND objsubid = 1 AND NOT granted
  AND database = (SELECT oid FROM pg_database WHERE datname = current_database())
  AND classid::bigint = ((key >> 32) & 4294967295)
  AND objid::bigint = (key & 4294967295)
'''),
      parameters: {'viewers': TypedValue(Type.textArray, viewers)},
    );
    // The holders already own these scopes, and the writer only observes or
    // seeds fixtures. Only the repository pool can be waiting on these keys.
    return result.single.single! as int;
  }

  Future<DateTime> databaseTime() async =>
      (await writer.execute('SELECT clock_timestamp()')).single.single!
          as DateTime;

  test(
    'repeated Field reads share one lock waiter and retain later sightings',
    () async {
      final repository = _fieldRepository(openPool(_burstSize + 2));
      await showPeer(_viewer, _inviter);
      await showPeer(_otherViewer, _otherPeer);
      await _readField(repository, _viewer);
      await _readField(repository, _otherViewer);
      final initialRows = await firstSeenRows(_viewer);
      expect(initialRows.map((row) => row.peer), [_inviter]);
      expect(await backfillMarkers(), [false]);

      await writer.executeWithOwnerScopes(
        [_viewer],
        '''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES ('$_tag', '$_viewer', 'Contacts', 'C', 0, 0)
''',
      );
      await writer.executeWithOwnerScopes(
        [_viewer],
        '''
INSERT INTO public.person_tag_member (tag_id, owner_id, person_id, source)
VALUES ('$_tag', '$_viewer', '$_inviter', $kPersonTagSourceManual)
''',
      );
      await writer.execute('''
INSERT INTO public.invite_genealogy (
  descendant_node_key, ancestor_node_key, descendant_user_id, ancestor_user_id,
  ancestor_user_created_at, descendant_user_created_at)
SELECT 'nk-' || d.id, 'nk-' || a.id, d.id, a.id, a.created_at, d.created_at
FROM public."user" a, public."user" d
WHERE a.id = '$_inviter' AND d.id = '$_laterNewcomer'
''');

      await showPeer(_viewer, _firstNewcomer);
      late DateTime commitBarrier;
      final waiters = await whileOwnerGraphScopeHeld(
        ownerGraph,
        _viewer,
        () async {
          for (var read = 0; read < _burstSize; read++) {
            if (read == 1) await showPeer(_viewer, _laterNewcomer);
            final snapshot = await _readField(repository, _viewer);
            _expectNewcomer(snapshot, _firstNewcomer);
            if (read == 0) {
              expect(
                snapshot.peers.map((peer) => peer.id),
                isNot(contains(_laterNewcomer)),
              );
            } else {
              _expectNewcomer(snapshot, _laterNewcomer);
            }
          }

          await showPeer(_otherViewer, _otherNewcomer);
          _expectNewcomer(
            await _readField(repository, _otherViewer),
            _otherNewcomer,
          );
          expect(
            (await firstSeenRows(_otherViewer))
                .where(
                  (row) => row.peer == _otherNewcomer,
                )
                .single
                .at,
            isNotNull,
            reason: 'The other viewer must commit before their read returns.',
          );
          expect(await firstSeenRows(_viewer), initialRows);
          return waitingBackends();
        },
        beforeCommit: () async => commitBarrier = await databaseTime(),
      );

      final stored = await waitForFirstSeen({_firstNewcomer, _laterNewcomer});
      expect(stored.map((row) => row.peer), [
        _inviter,
        _firstNewcomer,
        _laterNewcomer,
      ]);
      final now = await databaseTime();
      for (final row in stored.where((row) => row.peer != _inviter)) {
        expect(row.at, isNotNull, reason: row.peer);
        expect(
          row.at!.isBefore(commitBarrier),
          isFalse,
          reason:
              '${row.peer} must be timestamped at or after the commit barrier.',
        );
        expect(row.at!.isAfter(now), isFalse, reason: row.peer);
      }
      final memberships = await writer.execute('''
SELECT source::int FROM public.person_tag_member
WHERE owner_id = '$_viewer' AND tag_id = '$_tag' AND person_id = '$_laterNewcomer'
''');
      expect(memberships.map((row) => row.single), [kPersonTagSourceInherited]);

      await showPeer(_viewer, _nextNewcomer);
      await whileOwnerGraphScopeHeld(ownerGraph, _viewer, () async {
        _expectNewcomer(await _readField(repository, _viewer), _nextNewcomer);
        expect(await firstSeenRows(_viewer), stored);
      });
      final afterNextRelease = await waitForFirstSeen({_nextNewcomer});
      expect(
        afterNextRelease.singleWhere((row) => row.peer == _nextNewcomer).at,
        isNotNull,
      );
      expect(
        waiters,
        lessThanOrEqualTo(1),
        reason: 'One viewer must reserve at most one waiting backend.',
      );
    },
  );

  test(
    'repeated first reads share one backfill and initialize the Field',
    () async {
      final repository = _fieldRepository(openPool(_burstSize + 2));
      await showPeer(_viewer, _inviter);
      await showPeer(_viewer, _firstNewcomer);
      expect(await firstSeenRows(_viewer), isEmpty);
      expect(await backfillMarkers(), isEmpty);

      final waiters = await whileOwnerGraphScopeHeld(
        ownerGraph,
        _viewer,
        () async {
          for (var read = 0; read < _burstSize; read++) {
            final snapshot = await _readField(repository, _viewer);
            expect(
              snapshot.peers.map((peer) => peer.id),
              unorderedEquals([_inviter, _firstNewcomer]),
            );
            for (final peer in snapshot.peers) {
              expect(peer.isNew, isFalse, reason: peer.id);
              expect(peer.firstSeenAt, isNull, reason: peer.id);
            }
          }
          expect(await firstSeenRows(_viewer), isEmpty);
          expect(await backfillMarkers(), isEmpty);
          return waitingBackends();
        },
      );

      final initialized = await waitForFirstSeen({_inviter, _firstNewcomer});
      expect(initialized.map((row) => (row.peer, row.text)), [
        (_inviter, '-infinity'),
        (_firstNewcomer, '-infinity'),
      ]);
      expect(await backfillMarkers(), [false]);
      expect(
        waiters,
        lessThanOrEqualTo(1),
        reason: 'Initial backfill must reserve at most one waiting backend.',
      );
    },
  );

  test('deferred sightings leave a three-connection pool available', () async {
    final db = openPool(probePoolSize);
    final repository = _fieldRepository(db);
    await showPeer(_viewer, _inviter);
    await showPeer(_otherViewer, _otherPeer);
    await _readField(repository, _viewer);
    await showPeer(_viewer, _firstNewcomer);
    await warmFieldProbe(db, repository, _otherViewer);

    const retryLater = ConstellationExceptionCodes(
      ConstellationExceptionCode.retryLater,
    );
    final failures = await whileOwnerGraphScopeHeld(
      ownerGraph,
      _viewer,
      () async {
        final failures = <String>[];
        for (var read = 0; read < _burstSize; read++) {
          try {
            _expectNewcomer(
              await _readField(repository, _viewer),
              _firstNewcomer,
            );
          } on ConstellationException catch (error) {
            if (error.code.codeNumber != retryLater.codeNumber) rethrow;
            failures.add(
              'Only $read of $_burstSize Field reads returned before '
              'admission refused another read',
            );
            // Probe the saturated pool before releasing the lock.
            break;
          }
        }

        Future<void> probe(String label, Future<void> Function() action) async {
          final request = RequestContext(requestId: label)
            ..actor = _otherViewer;
          final elapsed = Stopwatch()..start();
          try {
            await request
                .run(action)
                .timeout(
                  _probeTimeout,
                  onTimeout: () {
                    final error = TimeoutException(label, _probeTimeout);
                    request.cancel(error);
                    throw error;
                  },
                );
            if (elapsed.elapsed > _interactiveDeadline) {
              failures.add('$label took ${elapsed.elapsedMilliseconds} ms');
            }
          } on ConstellationException catch (error) {
            if (error.code.codeNumber != retryLater.codeNumber) rethrow;
            failures.add('$label received admission retry-later');
          } on TimeoutException {
            failures.add('$label did not complete within $_probeTimeout');
          } finally {
            request.dispose();
          }
        }

        await Future.wait([
          probe('Another viewer’s Field read', () async {
            final snapshot = await _readField(repository, _otherViewer);
            expect(snapshot.peers.map((peer) => peer.id), contains(_otherPeer));
          }),
          probe('An unrelated interactive user lookup', () async {
            final user = await db.withConnectionScope(
              () => db.customSelect(
                '''SELECT display_name FROM public."user" WHERE id = '$_otherPeer' ''',
              ).getSingle(),
              actorUserId: _otherViewer,
              kind: MainDbWorkKind.interactive,
            );
            expect(user.read<String>('display_name'), _otherPeer);
          }),
        ]);
        return failures;
      },
    );

    await waitForFirstSeen({_firstNewcomer});
    expect(
      failures,
      isEmpty,
      reason:
          'Both unrelated requests must finish within 250 ms while the owner scope is held.',
    );
  }, tags: ['timing']);

  test(
    'Field sightings across locked viewers commit without blocking unrelated requests',
    () async {
      final db = openPool(probePoolSize);
      final repository = _fieldRepository(db);
      await seedUsers(
        [_thirdViewer, _thirdPeer, _probeViewer, _probePeer],
        keyPrefix: 'fxburst',
      );
      const seenPeers = {
        _viewer: _inviter,
        _otherViewer: _otherPeer,
        _thirdViewer: _thirdPeer,
        _probeViewer: _probePeer,
      };
      for (final MapEntry(key: viewer, value: peer) in seenPeers.entries) {
        await showPeer(viewer, peer);
        final snapshot = await _readField(repository, viewer);
        expect(snapshot.peers.single.id, peer, reason: viewer);
        expect((await firstSeenRows(viewer)).map((row) => row.peer), [peer]);
      }

      const newcomers = {
        _viewer: _firstNewcomer,
        _otherViewer: _otherNewcomer,
        _thirdViewer: _nextNewcomer,
      };
      for (final MapEntry(key: viewer, value: peer) in newcomers.entries) {
        await showPeer(viewer, peer);
      }

      await warmFieldProbe(db, repository, _probeViewer);

      final failures = <String>[];
      const retryLater = ConstellationExceptionCodes(
        ConstellationExceptionCode.retryLater,
      );
      Future<void> checkRequest(
        String label,
        String viewer,
        Future<void> Function() action, {
        Duration? deadline,
      }) async {
        final request = RequestContext(requestId: label)..actor = viewer;
        final elapsed = Stopwatch()..start();
        final timeout = deadline == null ? ownerGraphWriteLimit : _probeTimeout;
        try {
          await request
              .run(action)
              .timeout(
                timeout,
                onTimeout: () {
                  final error = TimeoutException(label, timeout);
                  request.cancel(error);
                  throw error;
                },
              );
          if (deadline != null && elapsed.elapsed > deadline) {
            failures.add('$label took ${elapsed.elapsedMilliseconds} ms');
          }
        } on ConstellationException catch (error) {
          if (error.code.codeNumber != retryLater.codeNumber) rethrow;
          failures.add('$label received admission retry-later');
        } on TimeoutException {
          failures.add('$label did not complete within $timeout');
        } finally {
          request.dispose();
        }
      }

      Future<int> exerciseContendedPool() async {
        for (final MapEntry(key: viewer, value: peer) in newcomers.entries) {
          _expectNewcomer(await _readField(repository, viewer), peer);
        }

        await Future.wait([
          checkRequest('Unrelated Field read', _probeViewer, () async {
            final snapshot = await _readField(repository, _probeViewer);
            expect(snapshot.peers.single.id, _probePeer);
          }, deadline: _interactiveDeadline),
          checkRequest('Interactive user lookup', _probeViewer, () async {
            final user = await db.withConnectionScope(
              () => db.customSelect(
                '''SELECT display_name FROM public."user" WHERE id = '$_probePeer' ''',
              ).getSingle(),
              actorUserId: _probeViewer,
              kind: MainDbWorkKind.interactive,
            );
            expect(user.read<String>('display_name'), _probePeer);
          }, deadline: _interactiveDeadline),
        ]);

        await showPeer(_thirdViewer, _laterNewcomer);
        await checkRequest(
          'Field read with a later sighting',
          _thirdViewer,
          () async {
            final snapshot = await _readField(repository, _thirdViewer);
            _expectNewcomer(snapshot, _laterNewcomer);
          },
        );
        return waitingBackends(newcomers.keys.toList());
      }

      final secondHolder = openDisposablePgDatabase(target);
      addTearDown(secondHolder.close);
      final thirdHolder = openDisposablePgDatabase(target);
      addTearDown(thirdHolder.close);
      late DateTime commitBarrier;
      final waiters = await whileOwnerGraphScopeHeld(
        ownerGraph,
        _viewer,
        () => whileOwnerGraphScopeHeld(
          OwnerGraphUnitOfWork(secondHolder),
          _otherViewer,
          () => whileOwnerGraphScopeHeld(
            OwnerGraphUnitOfWork(thirdHolder),
            _thirdViewer,
            exerciseContendedPool,
            beforeCommit: () async => commitBarrier = await databaseTime(),
          ),
        ),
      );

      // Check admission first so a rejected read reports pool exhaustion
      // directly, even if it prevented a sighting from reaching the writer.
      expect(
        waiters,
        lessThanOrEqualTo(1),
        reason:
            'At most one pool backend may wait across all three scopes. '
            'Request failures: $failures',
      );
      expect(
        failures,
        isEmpty,
        reason:
            'Both unrelated requests must finish within 250 ms, and the '
            'later sighting must be visible while the scopes are held.',
      );

      final sightings = await Future.wait([
        for (final MapEntry(key: viewer, value: peer) in newcomers.entries)
          waitForFirstSeen({
            peer,
            if (viewer == _thirdViewer) _laterNewcomer,
          }, viewer: viewer),
      ]);
      final checkedAt = await databaseTime();
      for (final rows in sightings) {
        for (final row in rows.where(
          (row) => !seenPeers.containsValue(row.peer),
        )) {
          expect(row.at, isNotNull, reason: row.peer);
          expect(row.at!.isBefore(commitBarrier), isFalse, reason: row.peer);
          expect(row.at!.isAfter(checkedAt), isFalse, reason: row.peer);
        }
      }
    },
    tags: ['timing'],
  );
}

ConstellationFieldRepository _fieldRepository(TenturaDb db) =>
    ConstellationFieldRepository(
      db,
      DriftUserProfileBatchLookup(db, UserAvailabilityRepository(db)),
    );

Future<ConstellationFieldSnapshot> _readField(
  ConstellationFieldRepository repository,
  String viewer,
) => repository.readSnapshot(
  viewerId: viewer,
  context: '',
  params: (
    filters: ConstellationFieldMembershipFilters.defaults,
    projection: ConstellationProjection.full,
  ),
);

void _expectNewcomer(ConstellationFieldSnapshot snapshot, String id) {
  final matches = snapshot.peers.where((peer) => peer.id == id);
  expect(matches, hasLength(1), reason: '$id should be on the Field');
  expect(matches.single.isNew, isTrue, reason: id);
  expect(matches.single.firstSeenAt, isNotNull, reason: id);
}
