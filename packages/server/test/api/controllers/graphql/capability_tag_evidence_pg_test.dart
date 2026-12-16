@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift_postgres/drift_postgres.dart';
import 'package:graphql_server2/graphql_server2.dart' show GraphQL;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/entity/jwt_entity.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';
import '../../../support/transaction_statement_recorder.dart';

const _viewer = 'Utagviewer001';
const _subject = 'Utagsubject01';
const _peer = 'Utagpeer00001';
const _stranger = 'Utagstranger1';
const _readable = 'Btagpublic001';
const _private = 'Btagprivate01';
const _marker = 'SECRET-NOTE-MARKER';
const _slug = 'transport';

typedef _Json = Map<String, dynamic>;
typedef _Page = ({List<_Json> events, String? nextCursor});

DateTime _time(_Json event) =>
    DateTime.parse(event['occurredAt'] as String).toUtc();

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CAPABILITY_TAG_EVIDENCE_TEST_DB',
    defaultNamePrefix: 'tentura_test_tag_evidence',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Connection writer;
  late GraphQL schema;
  late TransactionStatementRecorder recorder;
  late DateTime anchor;
  late int sequence;

  setUpAll(() async {
    final session = await setUpDisposablePgWriter(target: target);
    writer = session.writer;
    final env = target.databaseEnv;
    recorder = TransactionStatementRecorder.executing(
      PgDatabase.opened(
        Pool<dynamic>.withEndpoints([
          env.pgEndpoint,
        ], settings: env.pgPoolSettings),
        enableMigrations: false,
      ),
    );
    final db = TenturaDb.forTest(database: recorder);
    addTearDown(() => tearDownDisposablePgWriter(session: session, drift: db));
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    getIt
      ..skipDoubleRegistration = true
      ..registerSingleton<TenturaDb>(db)
      ..registerSingleton<TenturaDb>(db, instanceName: 'auth');
    await configureSessionDatabaseTestGraph(env);
    schema = graphqlSchema;
  });

  setUp(() async {
    await writer.execute('TRUNCATE public."user" CASCADE');
    const users = [_viewer, _subject, _peer, _stranger];
    for (final (index, id) in users.indexed) {
      await writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
'''),
        parameters: {'id': id, 'key': pgTestPublicKey('te', index + 1)},
      );
    }
    // Both viewers can see the peer but neither can see the stranger.
    await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount) VALUES
  ('$_viewer', '$_subject', 1), ('$_subject', '$_viewer', 1),
  ('$_viewer', '$_peer', 1), ('$_peer', '$_viewer', 1),
  ('$_subject', '$_peer', 1), ('$_peer', '$_subject', 1)
''');
    await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable, published_at)
VALUES ('$_readable', '$_viewer', 'Move a piano', '', 0, 0, true, now()),
       ('$_private', '$_peer', 'Private errand', '', 0, 0, false, now())
''');
    sequence = 0;
    final clock = await writer.execute("SELECT date_trunc('minute', now())");
    anchor = clock.single.single as DateTime;
  });

  Future<DateTime> add(
    int source,
    String actor, {
    String subject = _subject,
    String slug = _slug,
    String? beacon,
    String note = '',
    bool negative = false,
    bool deleted = false,
    int days = 0,
    int? minutes,
  }) async {
    sequence++;
    final created = anchor.subtract(
      Duration(days: days, minutes: minutes ?? sequence),
    );
    final rows = await writer.execute(
      Sql.named('''
INSERT INTO public.person_capability_event
  (id, subject_user_id, observer_user_id, tag_slug, source_type, beacon_id,
   note, is_negative, deleted_at, created_at)
VALUES (@id, @subject, @actor, @slug, @source, @beacon,
        @note, @negative, CASE WHEN @deleted THEN now() END, @created)
RETURNING created_at
'''),
      parameters: {
        'id': 'CEtag$sequence',
        'subject': subject,
        'actor': actor,
        'slug': slug,
        'source': source,
        'beacon': beacon,
        'note': note,
        'negative': negative,
        'deleted': deleted,
        'created': created,
      },
    );
    return (rows.single.single as DateTime).toUtc();
  }

  Future<void> block(String from, String to) async {
    await writer.execute(
      Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@a, @b, @a)
'''),
      parameters: {'a': from, 'b': to},
    );
  }

  Future<_Json> query(String document, String viewer) async =>
      await schema.parseAndExecute(
            document,
            globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: viewer)},
          )
          as _Json;

  Future<_Page> page({
    String viewer = _viewer,
    String subject = _subject,
    String slug = _slug,
    String? cursor,
  }) async {
    final result = await query('''
query {
  capabilityTagEvidence(targetId: "$subject", slug: "$slug"
    ${cursor == null ? '' : ', cursor: ${jsonEncode(cursor)}'}) {
    events {
      __typename kind actorUserId actorVisible occurredAt role tier
      beaconVisible beacon { id title }
    }
    nextCursor
  }
}
''', viewer);
    expect(result, isNot(contains('errors')));
    expect(jsonEncode(result), isNot(contains(_marker)));
    expect(result['capabilityTagEvidence'], isA<_Json>(), reason: '$result');
    final data = result['capabilityTagEvidence'] as _Json;
    expect(data, contains('nextCursor'));
    final events = (data['events'] as List).cast<_Json>();
    for (final event in events) {
      expect(event['role'], isA<String>());
      expect(event, contains('actorUserId'));
      expect(event, contains('beacon'));
    }
    return (events: events, nextCursor: data['nextCursor'] as String?);
  }

  group('Help tag evidence', () {
    for (final ownOutcome in [true, false]) {
      final confirmer = ownOutcome ? _viewer : _peer;
      final router = ownOutcome ? _peer : _viewer;
      test(
        'only the requested person and slug contribute distinct kinds and '
        'tiers with ${ownOutcome ? 'own' : 'network'} confirmation',
        () async {
          final outcome = await add(3, confirmer, beacon: _readable);
          final forward = await add(1, router, beacon: _readable);
          final seed = await add(4, router);
          await add(3, confirmer, slug: 'pets', beacon: _readable);
          await add(1, router, subject: _stranger);

          final events = (await page()).events;
          expect(events.map(_time), [outcome, forward, seed]);
          expect(events.map((e) => e['kind']), [
            'outcome_confirmation',
            'forward',
            'seed',
          ]);
          expect(
            events.map((e) => e['tier']),
            ownOutcome
                ? ['ownOutcome', 'networkSeed', 'networkSeed']
                : ['networkOutcome', 'ownRouting', 'ownRouting'],
          );
          expect(events.map((e) => e['actorUserId']), [
            confirmer,
            router,
            router,
          ]);
          expect(events.map((e) => e['actorVisible']), everyElement(isTrue));
          expect(events.last['beacon'], isNull);
          expect(events.last['beaconVisible'], isTrue);
        },
      );
    }

    for (final viewer in [_viewer, _subject]) {
      group(viewer == _subject ? 'On my own profile' : 'On another profile', () {
        test(
          'actor and Request access redact independently without dropping events',
          () async {
            final access = await writer.execute(
              Sql.named('''
SELECT public.beacon_can_read_content('$_readable', @viewer),
       public.beacon_can_read_content('$_private', @viewer)
'''),
              parameters: {'viewer': viewer},
            );
            expect(access.single, [true, false]);
            final times = [
              await add(3, _peer, beacon: _readable),
              await add(1, _peer, beacon: _private),
              await add(1, _stranger, beacon: _readable),
              await add(3, _stranger, beacon: _private, note: _marker),
              await add(4, _stranger),
            ];
            final events = (await page(viewer: viewer)).events;
            expect(events.map(_time), times);
            expect(events.map((e) => e['actorVisible']), [
              true,
              true,
              false,
              false,
              false,
            ]);
            expect(events.map((e) => e['actorUserId']), [
              _peer,
              _peer,
              null,
              null,
              null,
            ]);
            expect(events.map((e) => e['beaconVisible']), [
              true,
              false,
              true,
              false,
              true,
            ]);
            const request = {'id': _readable, 'title': 'Move a piano'};
            expect(events.map((e) => e['beacon']), [
              request,
              null,
              request,
              null,
              null,
            ]);
          },
        );

        test(
          'a named confirmation exposes no review note, impact or reasons',
          () async {
            final confirmed = await add(
              3,
              _peer,
              beacon: _readable,
              note: _marker,
            );
            final event = (await page(viewer: viewer)).events.single;
            expect(_time(event), confirmed);
            expect(event['kind'], 'outcome_confirmation');
            expect(event['actorUserId'], _peer);
            final type = event['__typename'] as String;
            final introspection = await query('''
query { __type(name: "$type") { fields(includeDeprecated: true) { name } } }
''', viewer);
            final fields = (introspection['__type'] as _Json)['fields'] as List;
            final names = fields.cast<_Json>().map((f) => f['name'] as String);
            expect(names, containsAll(['kind', 'actorUserId', 'role', 'tier']));
            expect(
              names.where(
                RegExp('note|impact|reason', caseSensitive: false).hasMatch,
              ),
              isEmpty,
            );
          },
        );

        test(
          'private labels, commitment roles, negatives and deletions are not evidence',
          () async {
            final kept = await add(3, _peer, beacon: _readable);
            await add(0, viewer);
            await add(0, _peer);
            await add(2, viewer, beacon: _readable);
            await add(3, viewer, deleted: true, beacon: _readable);
            await add(1, viewer, deleted: true, negative: true);
            await add(1, _stranger, negative: true);
            await add(4, _peer, deleted: true);
            expect((await page(viewer: viewer)).events.map(_time), [kept]);
          },
        );

        test(
          'outcomes last 365 days and forwards and seeds last 90 days',
          () async {
            final outcome = await add(3, _peer, days: 364, beacon: _readable);
            await add(3, _peer, days: 366, beacon: _private);
            final forward = await add(1, _peer, days: 89);
            await add(1, _peer, days: 91);
            final seed = await add(4, _peer, days: 89);
            await add(4, _stranger, days: 91);
            await add(3, _stranger, days: 800, beacon: _readable);
            expect((await page(viewer: viewer)).events.map(_time), [
              forward,
              seed,
              outcome,
            ]);
          },
        );

        for (final (from, to, action) in [
          (_peer, viewer, 'the actor blocks the viewer'),
          (viewer, _peer, 'the viewer blocks the actor'),
        ]) {
          test('the confirmation stays anonymous when $action', () async {
            final confirmation = await add(3, _peer, beacon: _readable);
            final kept = await add(1, _stranger);
            await block(from, to);
            final events = (await page(viewer: viewer)).events;
            expect(events.map(_time), [confirmation, kept]);
            expect(events.first['actorUserId'], isNull);
            expect(events.first['actorVisible'], isFalse);
            expect(events.first['beacon'], containsPair('id', _readable));
          });
        }
      });
    }

    test(
      'the same event uses the reader’s access, not the profile owner’s',
      () async {
        await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount) VALUES
  ('$_subject', '$_stranger', 1), ('$_stranger', '$_subject', 1)
''');
        const id = 'Btagowner0001';
        await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable, published_at)
VALUES ('$id', '$_subject', 'Collect keys', '', 0, 0, false, now())
''');
        final at = await add(1, _stranger, beacon: id);
        final owner = (await page(viewer: _subject)).events.single;
        expect(_time(owner), at);
        expect(owner['actorUserId'], _stranger);
        expect(owner['beacon'], {'id': id, 'title': 'Collect keys'});
        final other = (await page()).events.single;
        expect(_time(other), at);
        expect(other['actorUserId'], isNull);
        expect(other['actorVisible'], isFalse);
        expect(other['beacon'], isNull);
        expect(other['beaconVisible'], isFalse);
      },
    );

    for (final (from, to, action) in [
      (_subject, _peer, 'the subject blocks the actor'),
      (_peer, _subject, 'the actor blocks the subject'),
    ]) {
      test(
        'other viewers lose only that actor’s evidence when $action',
        () async {
          await add(1, _peer);
          final kept = await add(3, _viewer, beacon: _readable);
          await block(from, to);
          expect((await page()).events.map(_time), [kept]);
        },
      );
    }

    for (final (from, to, action) in [
      (_viewer, _subject, 'the viewer blocks the subject'),
      (_subject, _viewer, 'the subject blocks the viewer'),
    ]) {
      test('even viewer-authored evidence is hidden when $action', () async {
        await add(3, _viewer, beacon: _readable);
        await add(1, _peer);
        await block(from, to);
        expect((await page()).events, isEmpty);
      });
    }

    for (final hiddenSubject in [true, false]) {
      test(
        hiddenSubject
            ? 'a non-visible subject returns no evidence'
            : 'an unknown help tag returns no evidence',
        () async {
          final subject = hiddenSubject ? _stranger : _subject;
          final slug = hiddenSubject ? _slug : 'unknown_tag';
          await add(1, _viewer);
          await add(1, _viewer, subject: subject, slug: slug);
          // Calibrate the recorder on the allowed read before checking denial.
          Iterable<String> ledgerReads() => recorder.statements
              .map((s) => s.sql)
              .where(
                (sql) => sql.toLowerCase().contains('person_capability_event'),
              );
          recorder.statements.clear();
          expect((await page()).events, hasLength(1));
          expect(ledgerReads(), isNotEmpty);
          recorder.statements.clear();
          expect((await page(subject: subject, slug: slug)).events, isEmpty);
          expect(ledgerReads(), isEmpty);
        },
      );
    }

    test(
      'a viewer tombstone suppresses own and network evidence for just that tag',
      () async {
        await add(1, _viewer);
        await add(3, _peer, beacon: _readable);
        await add(0, _viewer, negative: true);
        final other = await add(1, _peer, slug: 'pets');
        expect((await page()).events, isEmpty);
        expect((await page(slug: 'pets')).events.map(_time), [other]);
      },
    );

    test('a routing mute retains only the viewer’s own evidence', () async {
      final own = await add(1, _viewer);
      final outcome = await add(3, _viewer, beacon: _readable);
      final seed = await add(4, _viewer);
      await add(3, _peer, beacon: _readable);
      await add(1, _peer);
      await add(4, _peer);
      await writer.execute('''
INSERT INTO public.capability_routing_mute (user_id, tag_slug)
VALUES ('$_subject', '$_slug')
''');
      expect((await page()).events.map(_time), [own, outcome, seed]);
    });

    test(
      'a cursor splits 25 events into the newest 20 and the remaining five exactly once',
      () async {
        final times = <DateTime>[];
        // Insert out of timestamp order, including repeated forwards by one actor.
        for (var i = 0; i < 25; i++) {
          times.add(await add(1, _peer, minutes: 1 + (i * 7) % 25));
        }
        times.sort((a, b) => b.compareTo(a));
        final first = await page();
        expect(first.events.map(_time), times.take(20));
        expect(first.nextCursor, isNotNull);
        final second = await page(cursor: first.nextCursor);
        expect(second.events.map(_time), times.skip(20));
        expect(second.nextCursor, isNull);
      },
    );
  });
}
