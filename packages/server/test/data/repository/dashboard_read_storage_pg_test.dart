@Tags(['pg'])
library;

import 'dart:async';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart' show Fake;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/dashboard_read_storage_repository.dart';
import 'package:tentura_server/data/repository/session_repository.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/request_context.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/dashboard_read_storage_contract.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/pg_wait.dart';

const _viewer = 'Udashviewer01';
const _other = 'Udashviewer02';
const _author = 'Udashauthor01';
const _unknown = 'Udashabsent01';
const _request = 'Bdashrequest1';
const _anotherRequest = 'Bdashrequest2';
const _unknownRequest = 'Bdashmissing1';
const _credential = 'Cdashfirst';
const _anotherCredential = 'Cdashsecond';
const _legacyToken = 'dashboard-legacy-cookie';
const _expiresIn = Duration(days: 1);
const _seenTables = [
  'beacon_room_seen',
  'beacon_items_seen',
  'beacon_people_seen',
  'beacon_activity_event',
  'person_field_first_seen',
  'person_field_first_seen_init',
];

// These callbacks are a test adapter, not the domain API. Bind the authenticated
// viewer here, call the real port however it takes its context, and project its
// results into test observations. Do not calculate results in the adapter.
typedef _ViewerDashboard = ({
  Future<DateTime> Function() lowerBound,
  Future<void> Function(_Event event, String operation) mark,
  Future<Map<_Event, _Read>> Function(List<_Event> events) marks,
});

_ViewerDashboard _dashboardFor(TenturaDb db, String account) {
  final DashboardReadStoragePort port = DashboardReadStorageRepository(db);
  Future<T> asViewer<T>(Future<T> Function() action) async {
    final context = RequestContext(requestId: 'dashboard-storage-test')
      ..actor = account;
    try {
      return await context.run(action);
    } finally {
      context.dispose();
    }
  }

  return (
    lowerBound: () => asViewer(port.transitionLowerBound),
    mark: (event, operation) => asViewer(
      () => port.markRead(_identity(event), operation),
    ),
    marks: (events) => asViewer(() async {
      final identities = {for (final event in events) event: _identity(event)};
      final reads = await port.readMarks(identities.values);
      return {
        for (final entry in identities.entries)
          if (reads[entry.value.key] case final read?)
            entry.key: (operation: read.operationId, readAt: read.readAt),
      };
    }),
  );
}

DashboardEventIdentity _identity(_Event event) => switch (event) {
  (beaconId: final id, type: _EventKind.newRequest, transitionAt: null) =>
    DashboardEventIdentity.newRequest(id),
  (beaconId: final id, type: _EventKind.closure, transitionAt: final at?) =>
    DashboardEventIdentity.transition(
      id,
      ConstellationFieldEventType.closure,
      at,
    ),
  (beaconId: final id, type: _EventKind.enoughHelp, transitionAt: final at?) =>
    DashboardEventIdentity.transition(
      id,
      ConstellationFieldEventType.enoughHelp,
      at,
    ),
  _ => throw ArgumentError.value(event, 'event'),
};

enum _EventKind { newRequest, closure, enoughHelp }

typedef _Event = ({String beaconId, _EventKind type, DateTime? transitionAt});
typedef _Read = ({String operation, DateTime readAt});

_Event _newRequest(String id) =>
    (beaconId: id, type: _EventKind.newRequest, transitionAt: null);
_Event _transition(_EventKind type, DateTime at) =>
    (beaconId: _request, type: type, transitionAt: at);

final class _UnusedUsers extends Fake implements UserRepositoryPort {}

final class _UnusedInvitations extends Fake
    implements InvitationRepositoryPort {}

SessionCase _sessionCase(SessionRepository sessions) {
  final env = Env(
    environment: Environment.test,
    publicKey: Env.kJwtPublicKey,
    privateKey: Env.kJwtPrivateKey,
    printEnv: false,
  );
  final logger = Logger('DashboardReadStoragePgTest');
  return SessionCase(
    sessions,
    AuthCase(_UnusedUsers(), _UnusedInvitations(), env: env, logger: logger),
    env: env,
    logger: logger,
  );
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_DASHBOARD_READ_STORAGE_TEST_DB',
    defaultNamePrefix: 'tentura_test_dashboard_reads',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  group('Upgrading a populated database', () {
    late Connection writer;

    setUpAll(() async {
      writer = await _openLegacy(target);
    });

    test(
      'one append-only migration upgrades populated storage without a backfill',
      () async {
        const preserved = [
          '"user"',
          'account_session',
          'beacon',
          'beacon_people_seen',
          'person_field_first_seen',
        ];
        final before = await _snapshot(writer, preserved);
        expect(before.values.map((rows) => rows.length), [2, 1, 1, 1, 1]);

        final migrations = dashboardStorageMigrations();
        expect(
          migrations,
          hasLength(1),
          reason: 'both Dashboard tables need one registered migration',
        );
        expect(migrations.keys.single.compareTo('0436'), greaterThan(0));
        expect(migrations.values.single, dashboardStorageTables);
        // Compare whole rows before m0439 intentionally drops beacon columns.
        await migrateDbSchemaThrough(writer, migrations.keys.single);
        expect(await _snapshot(writer, preserved), before);
        await _expectStorage(writer);
        for (final table in dashboardStorageTables) {
          expect(
            await _count(writer, table),
            0,
            reason: 'no backfill into $table',
          );
        }
      },
    );
  });

  group('Using a session created before the upgrade', () {
    late Connection writer;

    setUpAll(() async {
      writer = await _openLegacy(target);
    });

    test(
      'a live pre-upgrade session lazily initializes an immutable boundary across refresh and login',
      () async {
        await migrateDbSchema(writer);
        final db = openDisposablePgDatabase(target);
        addTearDown(db.close);
        final sessions = SessionRepository(db);
        final login = _sessionCase(sessions);
        final before = await _clock(writer);
        final session = await login.resolveSession(_legacyToken);
        expect(session?.accountId, _viewer);
        await _expectStorage(writer);
        expect(await _activation(writer, _other), isNull);

        final store = _dashboardFor(db, _viewer);
        final lower = await store.lowerBound();
        final after = await _clock(writer);
        final activation = await _activation(writer, _viewer);
        _expectWithin(activation, before, after);
        _expectInstant(lower, activation!.subtract(const Duration(hours: 168)));
        _expectInstant(await store.lowerBound(), lower);

        final refreshed = await login.accessTokenForAccount(
          _viewer,
          session: session!,
        );
        expect(
          refreshed['access_token'],
          isA<String>().having((s) => s.isNotEmpty, 'not empty', isTrue),
        );
        _expectInstant(await _activation(writer, _viewer), activation);
        _expectInstant(await store.lowerBound(), lower);
        expect(await login.createSession(accountId: _viewer), isNotEmpty);
        _expectInstant(await _activation(writer, _viewer), activation);
        _expectInstant(await store.lowerBound(), lower);
        expect(await _activation(writer, _other), isNull);
      },
    );
  });

  group('On a fresh database', () {
    late Connection writer;
    late TenturaDb mainDb;
    late SessionRepository sessions;

    setUpAll(() async {
      final fixture = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: fixture));
      writer = fixture.writer;
      mainDb = openDisposablePgDatabase(target);
      addTearDown(mainDb.close);
      final authDb = openDisposablePgDatabase(target);
      addTearDown(authDb.close);
      sessions = SessionRepository(authDb, mainDatabase: mainDb);
    });

    setUp(() async {
      await writer.execute('TRUNCATE public."user" CASCADE');
      await _seedAccounts(writer, [_viewer, _other, _author]);
    });

    for (final path in ['credential', 'no credential', 'shared login']) {
      test(
        'first $path session records UTC activation only for its account',
        () async {
          await _seedCredentials(writer, _viewer);
          final before = await _clock(writer);
          final login = _sessionCase(sessions);
          final token = switch (path) {
            'shared login' => await login.createSession(
              accountId: _viewer,
              credentialId: _credential,
            ),
            _ => (await sessions.create(
              accountId: _viewer,
              expiresIn: _expiresIn,
              credentialId: path == 'credential' ? _credential : null,
            )).token,
          };
          final after = await _clock(writer);
          final session = await login.resolveSession(token);
          expect(session?.accountId, _viewer);
          expect(
            session?.credentialId,
            path == 'no credential' ? null : _credential,
          );
          await _expectStorage(writer);
          final first = await _activation(writer, _viewer);
          _expectWithin(first, before, after);
          expect(await _activation(writer, _other), isNull);

          for (final id in [_credential, _credential, _anotherCredential]) {
            await sessions.create(
              accountId: _viewer,
              expiresIn: _expiresIn,
              credentialId: id,
            );
            _expectInstant(await _activation(writer, _viewer), first!);
          }
          await sessions.create(accountId: _other, expiresIn: _expiresIn);
          expect(await _activation(writer, _other), isNotNull);
          _expectInstant(await _activation(writer, _viewer), first!);
        },
      );
    }

    test(
      'a foreign credential creates neither an activation nor a session',
      () async {
        await _seedCredentials(writer, _other);
        await expectLater(
          sessions.create(
            accountId: _viewer,
            expiresIn: _expiresIn,
            credentialId: _credential,
          ),
          throwsA(isA<IdNotFoundException>()),
        );
        expect(await _sessionCount(writer, _viewer), 0);
        await _expectStorage(writer);
        expect(await _activation(writer, _viewer), isNull);
        expect(await _activation(writer, _other), isNull);
      },
    );

    test(
      'a main-database login rolls back or commits the session and activation together',
      () async {
        await _seedCredentials(writer, _viewer);
        final rollback = StateError('roll back the login');
        await expectLater(
          mainDb.withMutatingSystem(() async {
            await sessions.create(
              accountId: _viewer,
              expiresIn: _expiresIn,
              credentialId: _credential,
            );
            throw rollback;
          }),
          throwsA(same(rollback)),
        );
        expect(await _sessionCount(writer, _viewer), 0);
        await _expectStorage(writer);
        expect(await _activation(writer, _viewer), isNull);

        final before = await _clock(writer);
        await mainDb.withMutatingSystem(
          () => sessions.create(
            accountId: _viewer,
            expiresIn: _expiresIn,
            credentialId: _credential,
          ),
        );
        final after = await _clock(writer);
        expect(await _sessionCount(writer, _viewer), 1);
        _expectWithin(await _activation(writer, _viewer), before, after);
      },
    );

    for (final withLogin in [false, true]) {
      test(
        withLogin
            ? 'overlapping first session and lazy read select one boundary'
            : 'overlapping first lazy reads select one boundary',
        () async {
          await _expectStorage(writer);
          expect(await _activation(writer, _viewer), isNull);
          final (:db, env: _) = openMultiConnectionPgDatabase(target);
          addTearDown(db.close);
          final store = _dashboardFor(db, _viewer);
          final before = await _clock(writer);
          final results = await _overlap(db, [
            () => store.lowerBound(),
            if (withLogin)
              () async {
                final session = await SessionRepository(
                  db,
                ).create(accountId: _viewer, expiresIn: _expiresIn);
                expect(session.session.accountId, _viewer);
                final at = await _activation(writer, _viewer);
                expect(
                  at,
                  isNotNull,
                  reason:
                      'a successful session must already have an activation',
                );
                return at!.subtract(const Duration(hours: 168));
              }
            else
              () => store.lowerBound(),
          ]);
          final after = await _clock(writer);
          final at = await _activation(writer, _viewer);
          _expectWithin(at, before, after);
          for (final result in results) {
            _expectInstant(result, at!.subtract(const Duration(hours: 168)));
          }
        },
        tags: ['multi-connection'],
      );
    }

    test(
      'the stored activation gives a fixed UTC cutoff across DST and for older accounts',
      () async {
        await _expectStorage(writer);
        final store = _dashboardFor(mainDb, _viewer);
        final activated = DateTime.parse('2026-03-30T12:00:00.123456Z');
        final exact = DateTime.parse('2026-03-23T12:00:00.123456Z');
        await _insertActivation(writer, _viewer, activated);
        final lower = await mainDb.withTransaction(() async {
          await mainDb.customStatement(
            "SET LOCAL TIME ZONE 'Europe/Amsterdam'",
          );
          return store.lowerBound();
        });
        _expectInstant(lower, exact);
        final now = await _clock(writer);
        final historical = now.subtract(const Duration(days: 14));
        // Same relative event times for accounts of different ages. The older
        // account's recent-for-it event is long outside a moving seven-day window.
        await _insertActivation(writer, _other, historical);
        for (final (viewer, activation) in [
          (_viewer, activated),
          (_other, historical),
        ]) {
          final bound = await _dashboardFor(mainDb, viewer).lowerBound();
          _expectInstant(
            bound,
            activation.subtract(const Duration(hours: 168)),
          );
          for (final type in [_EventKind.closure, _EventKind.enoughHelp]) {
            final candidates = [
              _transition(
                type,
                activation.subtract(const Duration(days: 6, hours: 23)),
              ),
              _transition(
                type,
                activation.subtract(const Duration(days: 7, hours: 1)),
              ),
              _transition(
                type,
                activation.subtract(const Duration(hours: 168)),
              ),
              _transition(
                type,
                activation.subtract(
                  const Duration(hours: 168, microseconds: 1),
                ),
              ),
            ];
            // These are arithmetic examples against the returned cutoff, not
            // a query of persisted events. Queue selection is a separate slice.
            expect(
              candidates.where((event) => !event.transitionAt!.isBefore(bound)),
              [candidates[0], candidates[2]],
            );
          }
        }
        _expectInstant(await _activation(writer, _viewer), activated);
        expect(await _count(writer, dashboardEventReadTable), 0);
      },
    );

    test(
      'a new-Request mark round-trips for both an old and a current publication',
      () async {
        await _seedRequest(writer, _request, ageDays: 400);
        await _seedRequest(writer, _anotherRequest);
        await sessions.create(accountId: _viewer, expiresIn: _expiresIn);
        await _expectStorage(writer);
        final store = _dashboardFor(mainDb, _viewer);
        final events = [_newRequest(_request), _newRequest(_anotherRequest)];
        final lower = await store.lowerBound();
        final published = await writer.execute(
          'SELECT published_at FROM public.beacon ORDER BY published_at',
        );
        expect(_utc(published.first.single).isBefore(lower), isTrue);
        expect(_utc(published.last.single).isBefore(lower), isFalse);
        expect(await store.marks(events), isEmpty);
        for (final (i, event) in events.indexed) {
          await store.mark(event, 'old-or-current-$i');
        }
        final secondDeviceDb = openDisposablePgDatabase(target);
        addTearDown(secondDeviceDb.close);
        final read = await _dashboardFor(secondDeviceDb, _viewer).marks(events);
        expect(read.keys, unorderedEquals(events));
        expect(read[events[0]]?.operation, 'old-or-current-0');
        expect(read[events[1]]?.operation, 'old-or-current-1');
      },
    );

    test(
      'new, closure and successive enough-help marks are independent for each viewer',
      () async {
        await _seedRequest(writer, _request);
        await _expectStorage(writer);
        final store = _dashboardFor(mainDb, _viewer);
        for (final viewer in [_viewer, _other]) {
          await sessions.create(accountId: viewer, expiresIn: _expiresIn);
        }
        final otherStore = _dashboardFor(mainDb, _other);
        final at = await _clock(writer);
        final events = [
          _newRequest(_request),
          _transition(
            _EventKind.closure,
            at.add(const Duration(microseconds: 2)),
          ),
          _transition(_EventKind.enoughHelp, at),
          _transition(
            _EventKind.enoughHelp,
            at.add(const Duration(microseconds: 1)),
          ),
        ];
        for (final event in events.skip(1)) {
          await _seedTransition(writer, event);
        }
        expect(await store.marks(events), isEmpty);
        for (final (i, event) in events.indexed) {
          await store.mark(event, 'viewer-$i');
          final seen = await store.marks(events);
          expect(seen.keys, unorderedEquals(events.take(i + 1)));
          expect(seen[event]?.operation, 'viewer-$i');
          expect(await otherStore.marks(events), isEmpty);
        }
        await otherStore.mark(events.last, 'other-viewer');
        final otherSeen = await otherStore.marks(events);
        expect(otherSeen.keys, [events.last]);
        expect(otherSeen[events.last]?.operation, 'other-viewer');
        final viewerSeen = await store.marks(events);
        expect(viewerSeen.keys, unorderedEquals(events));
        for (final (i, event) in events.indexed) {
          expect(viewerSeen[event]?.operation, 'viewer-$i');
        }
        expect(await _count(writer, dashboardEventReadTable), 5);
      },
    );

    test(
      'sequential retries return the first operation and server read time without adding a row',
      () async {
        await _seedRequest(writer, _request);
        await _expectStorage(writer);
        await sessions.create(accountId: _viewer, expiresIn: _expiresIn);
        final store = _dashboardFor(mainDb, _viewer);
        final event = _newRequest(_request);
        final before = await _clock(writer);
        await store.mark(event, 'first-operation');
        final after = await _clock(writer);
        final read = await store.marks([event]);
        expect(read.keys, [event]);
        expect(read[event]?.operation, 'first-operation');
        _expectWithin(read[event]?.readAt, before, after);

        await store.mark(event, 'retry-operation');
        expect(await store.marks([event]), read);
        expect(await _count(writer, dashboardEventReadTable), 1);
      },
    );

    test(
      'concurrent marks converge on one winner and concurrent retries preserve it',
      () async {
        await _seedRequest(writer, _request);
        await _expectStorage(writer);
        final (:db, env: _) = openMultiConnectionPgDatabase(target);
        addTearDown(db.close);
        await sessions.create(accountId: _viewer, expiresIn: _expiresIn);
        final store = _dashboardFor(db, _viewer);
        final event = _newRequest(_request);
        await _auditMarkInserts(writer);
        final before = await _clock(writer);
        await _overlap(db, [
          () => store.mark(event, 'competing-a'),
          () => store.mark(event, 'competing-b'),
        ]);
        final after = await _clock(writer);
        final first = await store.marks([event]);
        expect(first.keys, [event]);
        expect(first[event]?.operation, isIn(['competing-a', 'competing-b']));
        _expectWithin(first[event]?.readAt, before, after);
        expect(await _count(writer, dashboardEventReadTable), 1);
        // Observe the actual INSERT winner, not merely whichever operation a
        // concurrent upsert happened to leave in the table after both returned.
        final inserted = await writer.execute(
          'SELECT operation_id, read_at FROM public.dashboard_test_mark_inserts',
        );
        expect(inserted, hasLength(1));
        final persisted = await writer.execute('''
SELECT $dashboardMarkOperationColumn::text, $dashboardMarkTimeColumn
FROM $dashboardSchema.$dashboardEventReadTable
''');
        expect(persisted.single.toList(), inserted.single.toList());
        _expectInstant(first[event]?.readAt, _utc(inserted.single[1]));

        await _overlap(db, [
          () => store.mark(event, 'retry-a'),
          () => store.mark(event, 'retry-b'),
        ]);
        expect(await store.marks([event]), first);
        expect(await _count(writer, dashboardEventReadTable), 1);
      },
      tags: ['multi-connection'],
    );

    test(
      'Dashboard rows reference real accounts and Requests and cascade only for deleted owners or Requests',
      () async {
        await _seedRequest(writer, _request);
        await _seedRequest(writer, _anotherRequest);
        await _expectStorage(writer);
        final event = _newRequest(_request);
        final otherEvent = _newRequest(_anotherRequest);
        final now = await _clock(writer);
        final foreignKeyViolation = throwsA(
          isA<ServerException>().having((e) => e.code, 'SQLSTATE', '23503'),
        );
        await expectLater(
          _insertActivation(writer, _unknown, now),
          foreignKeyViolation,
        );
        await expectLater(
          _insertMark(writer, _unknown, event, now),
          foreignKeyViolation,
        );
        await expectLater(
          _insertMark(writer, _viewer, _newRequest(_unknownRequest), now),
          foreignKeyViolation,
        );
        expect(await _count(writer, dashboardActivationTable), 0);
        expect(await _count(writer, dashboardEventReadTable), 0);

        for (final viewer in [_viewer, _other]) {
          final store = _dashboardFor(mainDb, viewer);
          await store.lowerBound();
          for (final id in [event, otherEvent]) {
            await store.mark(id, 'operation-$viewer-${id.beaconId}');
          }
        }
        expect(await _count(writer, dashboardActivationTable), 2);
        expect(await _count(writer, dashboardEventReadTable), 4);
        final otherStore = _dashboardFor(mainDb, _other);
        final otherActivation = await _activation(writer, _other);
        final otherMarks = await otherStore.marks([event, otherEvent]);
        expect(otherMarks.keys, unorderedEquals([event, otherEvent]));
        await writer.execute(
          'DELETE FROM public."user" WHERE id = \'$_viewer\'',
        );
        expect(await _count(writer, dashboardActivationTable), 1);
        expect(await _count(writer, dashboardEventReadTable), 2);
        expect(await _activation(writer, _viewer), isNull);
        expect(otherActivation, isNotNull);
        _expectInstant(await _activation(writer, _other), otherActivation!);
        expect(await otherStore.marks([event, otherEvent]), otherMarks);

        await writer.execute(
          "DELETE FROM public.beacon WHERE id = '$_request'",
        );
        expect(await _count(writer, dashboardEventReadTable), 1);
        expect(await otherStore.marks([event, otherEvent]), {
          otherEvent: otherMarks[otherEvent],
        });
        _expectInstant(await _activation(writer, _other), otherActivation);
      },
    );

    test(
      'a viewer-leading unique index supports looking up a list of event identities',
      () async {
        await _expectStorage(writer);
        final indexes = await writer.execute('''
SELECT array_agg(a.attname::text ORDER BY k.ordinality)
FROM pg_index i
CROSS JOIN LATERAL unnest(i.indkey::smallint[]) WITH ORDINALITY AS k(attnum, ordinality)
LEFT JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = k.attnum
WHERE i.indrelid = '$dashboardSchema.$dashboardEventReadTable'::regclass
  AND i.indisunique AND i.indisvalid AND i.indpred IS NULL
  AND k.ordinality <= i.indnkeyatts
GROUP BY i.indexrelid
''');
        expect(
          indexes.map((row) => (row.single! as List).cast<String?>()),
          contains(
            predicate<List<String?>>(
              (key) =>
                  key.isNotEmpty &&
                  key.first == dashboardMarkViewerColumn &&
                  dashboardEventIdentityColumns.every(key.contains),
            ),
          ),
          reason:
              'a unique key must start with the viewer and contain every '
              'event identity column',
        );
      },
    );

    test(
      'seen and Activity writes do not initialize or mark Dashboard, and Dashboard writes leave their rows unchanged',
      () async {
        await _seedRequest(writer, _request);
        await _seedAllSeen(writer);
        await _expectStorage(writer);
        expect(await _count(writer, dashboardActivationTable), 0);
        expect(await _count(writer, dashboardEventReadTable), 0);
        await withPgOwnerScopes(writer, [_viewer], (tx) async {
          for (final (table, time, owner) in [
            ('beacon_room_seen', 'last_seen_at', 'user_id'),
            ('beacon_people_seen', 'last_seen_at', 'user_id'),
            ('person_field_first_seen', 'first_seen_at', 'viewer_id'),
          ]) {
            expect(
              await tx.execute(
                "UPDATE public.$table SET $time = $time + interval '1 minute' WHERE $owner = '$_viewer' RETURNING $owner",
              ),
              hasLength(1),
            );
          }
        });
        expect(await _count(writer, dashboardActivationTable), 0);
        expect(await _count(writer, dashboardEventReadTable), 0);
        final before = await _snapshot(writer, _seenTables);
        for (final rows in before.values) {
          expect(rows, isNotEmpty);
        }
        final store = _dashboardFor(mainDb, _viewer);
        final event = _newRequest(_request);
        final lower = await store.lowerBound();
        _expectInstant(
          await _activation(writer, _viewer),
          lower.add(const Duration(hours: 168)),
        );
        expect(await _snapshot(writer, _seenTables), before);
        await store.mark(event, 'read-dashboard-only');
        expect(
          (await store.marks([event]))[event]?.operation,
          'read-dashboard-only',
        );
        expect(await _snapshot(writer, _seenTables), before);
      },
    );
  });
}

Future<Connection> _openLegacy(DisposablePgTarget target) async {
  final fixture = await setUpDisposablePgWriter(
    target: target,
    lastInclusiveVersion: '0436',
  );
  addTearDown(() => tearDownDisposablePgWriter(session: fixture));
  final writer = fixture.writer;
  await _seedAccounts(writer, [_viewer, _other]);
  await _seedRequest(writer, _request, author: _other);
  await writer.execute(
    Sql.named('''
INSERT INTO public.account_session (id, account_id, token_hash, expires_at)
VALUES ('Sdashlegacy01', @viewer, @hash, clock_timestamp() + interval '1 day')
'''),
    parameters: {
      'viewer': _viewer,
      'hash': SessionRepository.hashToken(_legacyToken),
    },
  );
  await _seedPeopleSeen(writer, _other);
  return writer;
}

Future<void> _seedAccounts(Connection writer, List<String> accounts) async {
  for (final (i, account) in accounts.indexed) {
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
      parameters: {'id': account, 'key': pgTestPublicKey('dashreads', i + 1)},
    );
  }
}

Future<void> _seedCredentials(Connection writer, String owner) async {
  for (final id in [_credential, _anotherCredential]) {
    await writer.execute(
      Sql.named('''
INSERT INTO public.account_credential (id, account_id, type, identifier)
VALUES (@id, @owner, 'email_otp', @email)
'''),
      parameters: {
        'id': id,
        'owner': owner,
        'email': '${id.toLowerCase()}@example.test',
      },
    );
  }
}

Future<void> _seedRequest(
  Connection writer,
  String id, {
  String author = _author,
  int ageDays = 0,
}) async {
  await writer.execute(
    Sql.named('''
INSERT INTO public.beacon (id, user_id, title, description, status, is_discoverable, published_at)
VALUES (@id, @author, 'Garden supplies', '', 0, true, clock_timestamp() - make_interval(days => @age))
'''),
    parameters: {'id': id, 'author': author, 'age': ageDays},
  );
}

Future<void> _seedPeopleSeen(Connection writer, String peer) async {
  await writer.execute('''
INSERT INTO public.beacon_people_seen (user_id, beacon_id, last_seen_at)
VALUES ('$_viewer', '$_request', clock_timestamp())
''');
  await withPgOwnerScopes(writer, [_viewer], (tx) async {
    await tx.execute('''
INSERT INTO public.person_field_first_seen (viewer_id, peer_id)
VALUES ('$_viewer', '$peer')
''');
  });
}

Future<void> _seedAllSeen(Connection writer) async {
  await _seedPeopleSeen(writer, _author);
  for (final table in ['beacon_room_seen', 'beacon_items_seen']) {
    await writer.execute('''
INSERT INTO public.$table (user_id, beacon_id, last_seen_at)
VALUES ('$_viewer', '$_request', clock_timestamp())
''');
  }
  await withPgOwnerScopes(writer, [_viewer], (tx) async {
    await tx.execute('''
INSERT INTO public.person_field_first_seen_init (viewer_id, backfill_pending)
VALUES ('$_viewer', false)
''');
  });
  await _seedTransition(
    writer,
    _transition(_EventKind.enoughHelp, await _clock(writer)),
  );
}

Future<void> _seedTransition(Connection writer, _Event event) async {
  await writer.execute(
    Sql.named('''
INSERT INTO public.beacon_activity_event (beacon_id, visibility, type, actor_id, diff, created_at)
VALUES (@beacon, ${BeaconActivityEventVisibilityBits.public},
        ${BeaconActivityEventTypeBits.beaconLifecycleChanged}, @actor,
        jsonb_build_object('fromStatus', ${BeaconStatus.open.smallintValue},
                           'toStatus', @destination::integer),
        @at)
'''),
    parameters: {
      'beacon': event.beaconId,
      'actor': _author,
      'destination':
          (event.type == _EventKind.closure
                  ? BeaconStatus.closed
                  : BeaconStatus.enoughHelp)
              .smallintValue,
      'at': event.transitionAt,
    },
  );
}

Future<Map<String, List<String>>> _snapshot(
  Connection writer,
  Iterable<String> tables,
) async => {
  for (final table in tables)
    table: (await writer.execute(
      'SELECT to_jsonb(t)::text AS row FROM public.$table t ORDER BY 1',
    )).map((row) => row.single! as String).toList(),
};

Future<void> _expectStorage(Connection writer) async {
  final tables = await writer.execute('''
SELECT table_name FROM information_schema.tables
WHERE table_schema = '$dashboardSchema' AND table_type = 'BASE TABLE'
  AND table_name IN ('$dashboardActivationTable', '$dashboardEventReadTable')
''');
  expect(
    tables.map((row) => row.single),
    unorderedEquals(dashboardStorageTables),
    reason: 'the migrated database must have both Dashboard storage tables',
  );
}

Future<int> _count(Connection writer, String table) async =>
    (await writer.execute(
          'SELECT count(*) FROM $dashboardSchema.$table',
        )).single.single!
        as int;

Future<int> _sessionCount(Connection writer, String account) async =>
    (await writer.execute(
          Sql.named(
            'SELECT count(*) FROM public.account_session WHERE account_id = @account',
          ),
          parameters: {'account': account},
        )).single.single!
        as int;

Future<DateTime?> _activation(Connection writer, String viewer) async {
  final rows = await writer.execute(
    Sql.named(
      'SELECT $dashboardActivationTimeColumn FROM $dashboardSchema.$dashboardActivationTable WHERE $dashboardActivationViewerColumn = @viewer',
    ),
    parameters: {'viewer': viewer},
  );
  expect(
    rows,
    hasLength(lessThanOrEqualTo(1)),
    reason: 'one activation per account',
  );
  return rows.isEmpty ? null : _utc(rows.single.single);
}

Future<void> _insertActivation(
  Connection writer,
  String viewer,
  DateTime at,
) async {
  await writer.execute(
    Sql.named(
      'INSERT INTO $dashboardSchema.$dashboardActivationTable ($dashboardActivationViewerColumn, $dashboardActivationTimeColumn) VALUES (@viewer, @at)',
    ),
    parameters: {'viewer': viewer, 'at': at},
  );
}

Future<void> _insertMark(
  Connection writer,
  String viewer,
  _Event event,
  DateTime at,
) async {
  await writer.execute(
    Sql.named(dashboardInsertMarkFixtureSql),
    parameters: {
      'viewer': viewer,
      'beacon': event.beaconId,
      'key': dashboardFixtureEventKey(
        event.beaconId,
        event.type.name,
        event.transitionAt,
      ),
      'at': at,
    },
  );
}

Future<void> _auditMarkInserts(Connection writer) async {
  await writer.execute('''
CREATE TABLE public.dashboard_test_mark_inserts (
  operation_id text NOT NULL, read_at timestamptz NOT NULL
)
''');
  addTearDown(() async {
    await writer.execute(
      'DROP TRIGGER IF EXISTS dashboard_test_mark_insert ON $dashboardSchema.$dashboardEventReadTable',
    );
    await writer.execute(
      'DROP FUNCTION IF EXISTS public.dashboard_test_log_mark_insert()',
    );
    await writer.execute('DROP TABLE public.dashboard_test_mark_inserts');
  });
  await writer.execute('''
CREATE FUNCTION public.dashboard_test_log_mark_insert() RETURNS trigger
LANGUAGE plpgsql AS \$\$
BEGIN
  INSERT INTO public.dashboard_test_mark_inserts (operation_id, read_at)
  VALUES (NEW.$dashboardMarkOperationColumn::text, NEW.$dashboardMarkTimeColumn);
  RETURN NEW;
END;
\$\$
''');
  await writer.execute('''
CREATE TRIGGER dashboard_test_mark_insert
AFTER INSERT ON $dashboardSchema.$dashboardEventReadTable
FOR EACH ROW EXECUTE FUNCTION public.dashboard_test_log_mark_insert()
''');
}

DateTime _utc(Object? value) => (value! as DateTime).toUtc();
Future<DateTime> _clock(Connection writer) async =>
    _utc((await writer.execute('SELECT clock_timestamp()')).single.single);

void _expectInstant(DateTime? actual, DateTime expected) {
  expect(actual?.isUtc, isTrue);
  expect(actual?.microsecondsSinceEpoch, expected.microsecondsSinceEpoch);
}

void _expectWithin(DateTime? actual, DateTime before, DateTime after) {
  expect(actual?.isUtc, isTrue);
  expect(
    actual?.microsecondsSinceEpoch,
    inInclusiveRange(
      before.microsecondsSinceEpoch,
      after.microsecondsSinceEpoch,
    ),
  );
}

/// Hold both leases at a barrier before releasing the competing operations.
Future<List<T>> _overlap<T>(
  TenturaDb db,
  List<Future<T> Function()> actions,
) async {
  final ready = Completer<void>();
  final backends = <int>{};
  return Future.wait([
    for (final action in actions)
      db.withConnectionScope(() async {
        final row = await db
            .customSelect('SELECT pg_backend_pid() AS pid')
            .getSingle();
        backends.add(row.read<int>('pid'));
        if (backends.length == actions.length) ready.complete();
        await ready.future.timeout(kStableStateWait);
        return action();
      }),
  ]).timeout(kStableStateWait + kCompletionWait);
}
