@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift_postgres/drift_postgres.dart';
import 'package:graphql_server2/graphql_server2.dart' show GraphQL;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/capability_cell_repository.dart';
import 'package:tentura_server/data/repository/witness_window_repository.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';
import '../../../support/tag_evidence_cursor_expectations.dart';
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
  late GraphqlController controller;
  late TenturaDb db;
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
    db = TenturaDb.forTest(database: recorder);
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
    controller = GraphqlController(env, schema: schema);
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
    final clock = await writer.execute('SELECT now()');
    anchor = (clock.single.single as DateTime).toUtc();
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
    int? days,
    int? minutes,
    DateTime? at,
    bool anonymous = false,
  }) async {
    sequence++;
    // Distinct days keep order and identity observable at public precision.
    // By default even the newest confirmation is past the disclosure delay.
    final created =
        at ??
        anchor.subtract(
          Duration(
            days: days ?? (minutes == null ? sequence + 1 : 0),
            minutes: minutes ?? sequence,
          ),
        );
    final rows = await writer.execute(
      Sql.named('''
INSERT INTO public.person_capability_event
  (id, subject_user_id, observer_user_id, tag_slug, source_type, beacon_id,
   note, is_negative, deleted_at, created_at${anonymous ? ', attribution' : ''})
VALUES (@id, @subject, @actor, @slug, @source, @beacon,
        @note, @negative, CASE WHEN @deleted THEN now() END, @created${anonymous ? ", 'anonymous'" : ''})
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
    final utc = (rows.single.single as DateTime).toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day);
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

  String evidenceDocument({
    String subject = _subject,
    String slug = _slug,
    String? cursor,
  }) =>
      '''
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
''';

  Future<_Page> page({
    String viewer = _viewer,
    String subject = _subject,
    String slug = _slug,
    String? cursor,
  }) async {
    final result = await query(
      evidenceDocument(subject: subject, slug: slug, cursor: cursor),
      viewer,
    );
    expect(result, isNot(contains('errors')));
    expect(jsonEncode(result), isNot(contains(_marker)));
    expect(result['capabilityTagEvidence'], isA<_Json>(), reason: '$result');
    final data = result['capabilityTagEvidence'] as _Json;
    expect(data.keys, unorderedEquals(['events', 'nextCursor']));
    final events = (data['events'] as List).cast<_Json>();
    for (final event in events) {
      expect(event['role'], isA<String>());
      expect(event, contains('actorUserId'));
      expect(event, contains('beacon'));
    }
    return (events: events, nextCursor: data['nextCursor'] as String?);
  }

  group('Private evidence pagination', () {
    DateTime evidenceDay() =>
        DateTime.utc(anchor.year, anchor.month, anchor.day - 4);

    Future<List<String>> addConfirmations({bool tied = false}) async {
      final noon = evidenceDay().add(const Duration(hours: 12));
      final ids = <String>[];
      for (var i = 0; i < 21; i++) {
        final id = 'Btagpage${i.toString().padLeft(5, '0')}';
        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable, published_at)
VALUES (@id, '$_viewer', @title, '', 0, 0, true, now() - interval '7 days')
'''),
          parameters: {'id': id, 'title': 'Delivery $i'},
        );
        await add(
          3,
          _peer,
          beacon: id,
          at: tied
              ? noon.add(const Duration(microseconds: 123456))
              : noon.subtract(Duration(minutes: i)),
        );
        ids.add(id);
      }
      return ids;
    }

    Future<({String id, DateTime at})> ledgerPosition(String request) async {
      final rows = await writer.execute(
        Sql.named('''
SELECT id, created_at FROM public.person_capability_event
WHERE subject_user_id = '$_subject' AND tag_slug = '$_slug' AND beacon_id = @request
'''),
        parameters: {'request': request},
      );
      return switch (rows.single) {
        [final String id, final DateTime at] => (id: id, at: at.toUtc()),
        _ => fail('Expected a ledger row with an ID and timestamp'),
      };
    }

    Iterable<String> requests(_Page result) => result.events.map(
      (event) => (event['beacon'] as _Json)['id'] as String,
    );

    for (final tied in [false, true]) {
      test(
        tied
            ? 'pages timestamp ties exactly once without revealing the boundary row'
            : 'pages same-day confirmations in order without revealing the boundary time',
        () async {
          final ids = await addConfirmations(tied: tied);
          final first = await page();
          expect(first.events, hasLength(20));
          expect(first.nextCursor, isNotEmpty);
          final cursor = first.nextCursor!;
          final second = await page(cursor: cursor);
          expect(second.events, hasLength(1));
          expect(second.nextCursor, isNull);
          final returned = [...requests(first), ...requests(second)];
          expect(returned, tied ? unorderedEquals(ids) : orderedEquals(ids));
          expect(
            [...first.events, ...second.events].map((e) => e['occurredAt']),
            everyElement(evidenceDay().toIso8601String()),
          );

          final boundary = await ledgerPosition(requests(first).last);
          expectOpaqueTagEvidenceCursor(
            cursor: cursor,
            encodedPayload: cursor,
            occurredAt: boundary.at,
            ledgerId: boundary.id,
          );
        },
      );
    }

    test('rejects a client-supplied timestamp and ledger ID', () async {
      final ids = await addConfirmations();
      final first = await page();
      expect(requests(first), orderedEquals(ids.take(20)));

      Future<_Json> wirePage(String cursor) async {
        final response = await controller.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v2/graphql'),
            headers: {'content-type': 'application/json'},
            context: {kGlobalInputQueryJwt: const JwtEntity(sub: _viewer)},
            body: jsonEncode({'query': evidenceDocument(cursor: cursor)}),
          ),
        );
        final body = jsonDecode(await response.readAsString()) as _Json;
        expect(response.statusCode, 200, reason: '$body');
        return body;
      }

      expect(first.nextCursor, isNotEmpty);
      final valid = await wirePage(first.nextCursor!);
      expect(valid['errors'], isNull, reason: '$valid');
      final validPage =
          (valid['data'] as _Json)['capabilityTagEvidence'] as _Json;
      expect(validPage['events'], [
        containsPair('beacon', containsPair('id', ids.last)),
      ]);

      final boundary = await ledgerPosition(ids[19]);
      final cursor = base64Url.encode(
        utf8.encode(jsonEncode([boundary.at.toIso8601String(), boundary.id])),
      );
      final body = await wirePage(cursor);
      expect(
        body['errors'],
        allOf(isA<List<Object?>>(), isNotEmpty),
        reason: '$body',
      );
      final data = body['data'] as _Json?;
      final evidence = data?['capabilityTagEvidence'] as _Json?;
      expect(evidence?['events'], anyOf(isNull, isEmpty), reason: '$body');
    });
  });

  group('Confirmation attribution', () {
    for (final (reader, role) in [
      (_viewer, 'another viewer'),
      (_subject, 'the subject'),
      (_peer, 'the anonymous confirmer'),
    ]) {
      test(
        '$role sees only the named confirmation, without a hidden count',
        () async {
          final day = await add(3, _viewer, days: 3, beacon: _readable);
          final before = await page(viewer: reader);
          expect(before.events.single['occurredAt'], day.toIso8601String());
          await add(3, _peer, days: 2, beacon: _readable, anonymous: true);
          final result = await page(viewer: reader);
          expect(result.nextCursor, isNull);
          expect(result.events, before.events);
          final event = result.events.single;
          expect(event['kind'], 'outcome_confirmation');
          expect(event['actorUserId'], _viewer);
          expect(event['actorVisible'], isTrue);
          expect(event['beacon'], containsPair('id', _readable));
          // A count must not be selectable even if the usual query omits it.
          Future<Iterable<String>> fields(String type) async {
            final response = await query('''
query { __type(name: "$type") { fields(includeDeprecated: true) { name } } }
''', reader);
            final fields = (response['__type'] as _Json)['fields'] as List;
            return fields.cast<_Json>().map((f) => f['name'] as String);
          }

          expect(
            await fields('v2_TagEvidencePage'),
            unorderedEquals(['events', 'nextCursor']),
          );
          expect(
            await fields(event['__typename'] as String),
            unorderedEquals(event.keys.where((key) => key != '__typename')),
          );
        },
      );
    }

    test(
      'anonymous and recent confirmations keep the named network tier and explanation',
      () async {
        // Admit one peer without requiring a live MeritRank service. Rebuild the
        // real evidence cell after each ledger change, never reuse a prior score.
        await WitnessWindowRepository(db).storeWindow(
          egoId: _viewer,
          normalizedContext: '',
          weights: const [
            WitnessWeight(witnessUserId: _peer, m: 1, admitted: true),
          ],
        );
        Future<_Json> projection() async {
          await CapabilityCellRepository(db).rebuildCell(
            const CellRef(
              observerUserId: _peer,
              subjectUserId: _subject,
              tagSlug: _slug,
            ),
          );
          final result = await query('''
query {
  subjectiveTags(targetId: "$_subject") { tagSlug tier explanationKey }
}
''', _viewer);
          expect(result, isNot(contains('errors')));
          final tags = (result['subjectiveTags'] as List).cast<_Json>();
          expect(tags, hasLength(1));
          return tags.single;
        }

        await add(3, _peer, days: 2, beacon: _readable);
        final named = await projection();
        expect(named, {
          'tagSlug': _slug,
          'tier': 'networkOutcome',
          'explanationKey': 'network_results',
        });
        expect((await page()).events, hasLength(1));
        await writer.execute('''
UPDATE public.person_capability_event SET created_at = now() - interval '1 minute'
WHERE subject_user_id = '$_subject' AND tag_slug = '$_slug'
''');
        expect(await projection(), named);
        expect((await page()).events, isEmpty);
        await writer.execute('''
UPDATE public.person_capability_event
SET attribution = 'anonymous', created_at = now() - interval '2 days'
WHERE subject_user_id = '$_subject' AND tag_slug = '$_slug'
''');
        expect(await projection(), named);
        expect((await page()).events, isEmpty);
      },
    );

    test('only the confirmation past 24 hours identifies its actor', () async {
      await add(3, _viewer, minutes: 24 * 60 - 1, beacon: _readable);
      await add(3, _peer, minutes: 24 * 60 + 1, beacon: _readable);
      final result = await page();
      expect(result.events, hasLength(1));
      expect(result.events.single['kind'], 'outcome_confirmation');
      expect(result.events.single['actorUserId'], _peer);
    });

    test(
      'one-minute-old forwards and seeds appear immediately but confirmations wait',
      () async {
        await add(3, _peer, minutes: 1, beacon: _readable);
        await add(1, _peer, minutes: 1, beacon: _readable);
        await add(4, _peer, minutes: 1);
        final events = (await page()).events;
        expect(
          events.map((e) => e['kind']),
          unorderedEquals(['forward', 'seed']),
        );
        expect(events.map((e) => e['actorUserId']), everyElement(_peer));
      },
    );

    test(
      'all evidence exposes the UTC calendar day at midnight, not the event time',
      () async {
        final day = DateTime.utc(anchor.year, anchor.month, anchor.day - 3);
        final at = day.add(const Duration(hours: 15, minutes: 42, seconds: 7));
        await add(3, _peer, at: at, beacon: _readable);
        await add(1, _peer, at: at, beacon: _readable);
        await add(4, _peer, at: at);
        final events = (await page()).events;
        expect(
          events.map((e) => e['kind']),
          unorderedEquals(['outcome_confirmation', 'forward', 'seed']),
        );
        expect(
          events.map((e) => e['occurredAt']),
          everyElement(day.toIso8601String()),
        );
      },
    );

    test(
      'pagination fills both pages from eligible confirmations only, without repeats',
      () async {
        // Each confirmation needs a distinct Request. All 21 visible events
        // share a public date, so rounding the cursor timestamp loses page two.
        final ids = List.generate(
          29,
          (i) => 'Btagpage${i.toString().padLeft(5, '0')}',
        );
        final day = DateTime.utc(anchor.year, anchor.month, anchor.day - 4, 12);
        for (final (i, id) in ids.indexed) {
          await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable, published_at)
VALUES ('$id', '$_viewer', 'Delivery $i', '', 0, 0, true, now() - interval '7 days')
''');
          if (i < 21) {
            await add(
              3,
              _peer,
              beacon: id,
              at: day.subtract(Duration(minutes: i)),
            );
          } else if (i >= 26) {
            await add(3, _peer, beacon: id, minutes: i);
          }
        }
        Iterable<String> requests(_Page result) => result.events.map(
          (event) => (event['beacon'] as _Json)['id'] as String,
        );
        Future<void> expectVisiblePages() async {
          final first = await page();
          expect(requests(first), orderedEquals(ids.take(20)));
          expect(first.nextCursor, isNotEmpty);
          final second = await page(cursor: first.nextCursor);
          expect(requests(second), [ids[20]]);
          expect(second.nextCursor, isNull);
        }

        await expectVisiblePages();
        for (final id in ids.getRange(21, 26)) {
          await add(3, _peer, beacon: id, days: 2, anonymous: true);
        }
        await expectVisiblePages();
      },
    );
  });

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
          times.add(await add(1, _peer, days: 1 + (i * 7) % 25, minutes: 0));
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
