@Tags(['pg'])
library;

import 'package:graphql_server2/graphql_server2.dart' show GraphQL;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/port/help_offer_repository_port.dart';
import 'package:tentura_server/env.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';

const _viewer = 'Ufieldedge001';
const _other = 'Ufieldedge003';
const _author = 'Ufieldedge002';
const _request = 'Bfieldedge001';

// Coverage: real registered GraphQL mutations and queries, production DI and
// migrated PostgreSQL (the Field read, the hidden-items query and the per-person
// items query all go through the shared visibility predicates). Edge cases of
// the personal Field exclusion: cancelled forwards, a For-you rejection that
// must not be stuck as a hide, and unhiding after read access is lost; and a
// person's Closed tab for a Request stored with the legacy closed status.
// Input device, viewport and locale are n/a (server only).
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FIELD_HIDE_EDGE_CASES_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_field_hide_edge_cases',
  );
  final unavailable = await pgSkipReason(target);
  if (unavailable != null) {
    test('Postgres unavailable', () {}, skip: unavailable);
    return;
  }

  late DisposablePgWriterSession session;
  late Connection writer;
  late GraphQL schema;

  setUpAll(() async {
    session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: true,
    );
    writer = session.writer;
    final pg = target.databaseEnv;
    await configureDependencies(
      Env(
        environment: Environment.dev,
        serverUri: Uri.parse('http://127.0.0.1:2080'),
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: pg.pgHost,
        pgPort: pg.pgPort,
        pgDatabase: pg.pgDatabase,
        pgUsername: pg.pgUsername,
        pgPassword: pg.pgPassword,
        publicOrigin: 'http://127.0.0.1:2080',
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
      ),
    );
    await getIt.allReady(ignorePendingAsyncCreation: true);
    schema = graphqlSchema;
  });

  tearDownAll(() async {
    await getIt.reset();
    await tearDownDisposablePgWriter(session: session);
  });

  setUp(() async {
    await writer.execute('TRUNCATE public."user" CASCADE');
    for (final (index, id) in [_viewer, _author, _other].indexed) {
      await writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
        parameters: {
          'id': id,
          'key': pgTestPublicKey('field-hide-edge-cases', index + 1),
        },
      );
    }
    await writer.execute(
      Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@viewer, @author, 1), (@author, @viewer, 1), ('$_other', @author, 1), (@author, '$_other', 1)
'''),
      parameters: {'viewer': _viewer, 'author': _author},
    );
    await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable,
   published_at, expires_at)
VALUES ('$_request', '$_author', 'Help with the garden', '', 0, 0, true, now(), NULL)
''');
  });

  Future<Map<String, dynamic>> run(
    String document, {
    String as = _viewer,
  }) async =>
      await schema.parseAndExecute(
            document,
            globalVariables: {
              kGlobalInputQueryJwt: JwtEntity(sub: as),
            },
          )
          as Map<String, dynamic>;

  Future<void> change(
    String operation, {
    String viewer = _viewer,
    String? duration,
  }) async {
    final term = duration == null ? '' : ', duration: "$duration"';
    final result = await run(
      'mutation { $operation(targetKind: 0, targetId: "$_request"$term) }',
      as: viewer,
    );
    expect(
      result[operation],
      isTrue,
      reason: '$operation must acknowledge the viewer action: $result',
    );
  }

  Future<bool> inField() async {
    final result = await run(
      'query { constellationField(projection: FULL) { requests { id } } }',
    );
    final payload = result['constellationField'] as Map;
    return (payload['requests'] as List).any(
      (row) => (row as Map)['id'] == _request,
    );
  }

  Future<List<String>> hiddenItemIds() async {
    final result = await run('query { fieldHiddenItems { targetId } }');
    expect(result['fieldHiddenItems'], isA<List<Object?>>());
    return [
      for (final row in result['fieldHiddenItems'] as List)
        (row as Map)['targetId'] as String,
    ];
  }

  Future<Map<String, dynamic>> authorItems(String bucket) async {
    final result = await run(
      'query { personFieldItems(personId: "$_author", bucket: "$bucket") '
      '{ items { id hidden } counts { active closed hidden } } }',
    );
    expect(
      result['personFieldItems'],
      isA<Map<String, dynamic>>(),
      reason: 'personFieldItems must return a page: $result',
    );
    return result['personFieldItems'] as Map<String, dynamic>;
  }

  // The author forwards the Request to the viewer, as the app does.
  Future<void> forwardToViewer() async {
    final result = await run(
      'mutation { beaconForward(id: "$_request", recipientIds: ["$_viewer"], '
      'note: "Please take a look") { deliveredRecipientIds } }',
      as: _author,
    );
    expect(
      (result['beaconForward'] as Map)['deliveredRecipientIds'],
      [_viewer],
      reason: 'the forward must be delivered: $result',
    );
  }

  Future<List<String>> stored() async => [
    for (final row in await writer.execute('''
SELECT to_jsonb(h)::text FROM public.field_hidden h ORDER BY viewer_id
'''))
      row.single! as String,
  ];

  Future<void> expire() async {
    final changed = await writer.execute('''
UPDATE public.field_hidden SET hidden_at = hidden_at - interval '2 days',
  expires_at = expires_at - interval '2 days'
WHERE viewer_id = '$_viewer' RETURNING expires_at < now()
''');
    expect(changed.single.single, isTrue);
  }

  Future<Map<String, dynamic>> termRow() async {
    final result = await run(
      'query { fieldHiddenItems { targetId hiddenAt expiresAt } }',
    );
    final item =
        (result['fieldHiddenItems'] as List).single as Map<String, dynamic>;
    expect(item['targetId'], _request);
    expect(item, contains('expiresAt'));
    return item;
  }

  group('Field hide terms', () {
    test(
      'the SQL hide ends at transaction time, not one instant later',
      () async {
        await change('fieldHide');
        await writer.runTx((tx) async {
          for (final seconds in [1, 0, -1]) {
            await tx.execute('''
UPDATE public.field_hidden SET hidden_at = now() + interval '$seconds seconds' - interval '24 hours',
  expires_at = now() + interval '$seconds seconds' WHERE viewer_id = '$_viewer'
''');
            final rows = await tx.execute('''
SELECT public.field_item_hidden('$_viewer', 0, '$_request'),
       public.field_item_visible('$_viewer', 0, '$_request')
''');
            expect(rows.single.toList(), [
              seconds > 0,
              seconds <= 0,
            ], reason: 'expires_at - now() = $seconds s');
          }
        });
      },
    );

    test(
      'expiry alone restores the Field and active person bucket without rewriting the row',
      () async {
        await change('fieldHide', duration: 'DAY');
        expect(await inField(), isFalse);
        expect(await hiddenItemIds(), [_request]);
        expect((await authorItems('hidden'))['counts'], {
          'active': 0,
          'closed': 0,
          'hidden': 1,
        });
        await expire();
        final before = await stored();
        expect(before, hasLength(1));
        expect(await inField(), isTrue);
        expect(await hiddenItemIds(), isEmpty);
        final page = await authorItems('active');
        expect(page['items'], [
          {'id': _request, 'hidden': false},
        ]);
        expect(page['counts'], {'active': 1, 'closed': 0, 'hidden': 0});
        expect((await authorItems('hidden'))['items'], isEmpty);
        expect(await stored(), before);
      },
    );

    for (final event in ['expiry', 'a new forward', 'a declined offer']) {
      test('hiding again after $event starts one fresh DAY', () async {
        if (event == 'a declined offer') {
          await getIt<HelpOfferRepositoryPort>().upsert(
            beaconId: _request,
            userId: _viewer,
            message: 'I can help',
          );
        }
        await change(
          'fieldHide',
          duration: event == 'expiry' ? 'DAY' : 'FOREVER',
        );
        final first = await termRow();
        expect(await inField(), isFalse);
        switch (event) {
          case 'expiry':
            await expire();
          case 'a new forward':
            await forwardToViewer();
          case 'a declined offer':
            final result = await run(
              'mutation { declineHelpOffer(id: "$_request", offerUserId: "$_viewer", reason: "other") { status } }',
              as: _author,
            );
            expect(result['declineHelpOffer'], isNotNull);
        }
        expect(await inField(), isTrue);
        expect(await hiddenItemIds(), isEmpty);
        final start =
            (await writer.execute('SELECT clock_timestamp()')).single.single!
                as DateTime;
        await change('fieldHide', duration: 'DAY');
        final row = await termRow();
        final hidden = DateTime.parse(row['hiddenAt'] as String);
        final expires = DateTime.parse(row['expiresAt'] as String);
        expect(
          hidden.isAfter(DateTime.parse(first['hiddenAt'] as String)),
          isTrue,
        );
        expect(hidden.isBefore(start), isFalse);
        expect(expires.difference(hidden), const Duration(hours: 24));
        final rows = await writer.execute(
          'SELECT hidden_at, expires_at FROM public.field_hidden',
        );
        expect(rows.single.toList(), [hidden, expires]);
        expect(await inField(), isFalse);
      });
    }

    for (final event in ['expiry', 'admission', 'lost read access']) {
      test('unhide after $event deletes only the callers row', () async {
        await change('fieldHide', viewer: _other, duration: 'WEEK');
        final other = await stored();
        expect(other, hasLength(1));
        expect(
          (await writer.execute('''
SELECT expires_at - hidden_at = interval '168 hours' FROM public.field_hidden WHERE viewer_id = '$_other'
''')).single.single,
          isTrue,
        );
        await change('fieldHide', duration: 'DAY');
        switch (event) {
          case 'expiry':
            await expire();
          case 'admission':
            await getIt<BeaconRoomRepositoryPort>().inviteOfferUserToBeaconRoom(
              beaconId: _request,
              offerUserId: _viewer,
              authorUserId: _author,
            );
            expect(
              (await writer.execute(
                "SELECT room_access FROM public.beacon_participant WHERE beacon_id = '$_request' AND user_id = '$_viewer'",
              )).single.single,
              3,
            );
          case 'lost read access':
            await writer.execute(
              "UPDATE public.beacon SET is_discoverable = false WHERE id = '$_request'",
            );
            expect(
              (await writer.execute(
                "SELECT public.beacon_can_read_content('$_request', '$_viewer')",
              )).single.single,
              isFalse,
            );
        }
        expect(await hiddenItemIds(), isEmpty);
        expect(await stored(), hasLength(2));
        await change('fieldUnhide');
        expect(await stored(), other);
        await change('fieldUnhide');
        expect(await stored(), other);
      });
    }
  });

  group('Cancelled forwards after a hide', () {
    test(
      'a forward that was cancelled keeps the Request hidden FOREVER',
      () async {
        await change('fieldHide', duration: 'FOREVER');
        expect(await termRow(), containsPair('expiresAt', null));
        expect(await inField(), isFalse);
        await forwardToViewer();
        // The new forward brings the Request back while it is active...
        expect(await inField(), isTrue);
        final edgeId = await writer.execute('''
SELECT id FROM public.beacon_forward_edge WHERE beacon_id = '$_request'
''');
        final cancelled = await run(
          'mutation { beaconForwardCancel(id: "${edgeId.single.single}") }',
          as: _author,
        );
        expect(cancelled['beaconForwardCancel'], isTrue, reason: '$cancelled');
        // ...and a cancelled forward is no addressed event at all.
        expect(
          await inField(),
          isFalse,
          reason: 'a cancelled forward must not keep undoing the hide',
        );
        expect(await hiddenItemIds(), [_request]);
      },
    );
  });

  group('A For-you rejection is not a Field hide', () {
    // «Can't help» on a For-you item, as the viewer sends it from the app.
    Future<void> reject() async {
      final result = await run(
        'mutation { beaconCantHelp(id: "$_request", message: "Busy this week") }',
      );
      expect(result['beaconCantHelp'], isTrue, reason: '$result');
    }

    for (final term in ['DAY', 'WEEK', 'FOREVER']) {
      test(
        'Field hide terms: $term leaves a rejection in force through unhide',
        () async {
          await forwardToViewer();
          await reject();
          Future<List<String>> snapshot() async => [
            for (final row in await writer.execute('''
SELECT to_jsonb(i)::text FROM public.inbox_item i
UNION ALL SELECT to_jsonb(n)::text FROM public.notification_outbox n ORDER BY 1
'''))
              row.single! as String,
          ];
          expect(
            (await writer.execute(
              "SELECT status FROM public.inbox_item WHERE user_id = '$_viewer' AND beacon_id = '$_request'",
            )).single.single,
            2,
          );
          final before = await snapshot();
          await change('fieldHide', duration: term);
          expect(await hiddenItemIds(), [_request]);
          expect(await snapshot(), before);
          expect(await inField(), isFalse);
          expect(
            await termRow(),
            containsPair(
              'expiresAt',
              term == 'FOREVER' ? isNull : isA<String>(),
            ),
          );
          if (term != 'FOREVER') {
            await writer.execute(
              "UPDATE public.field_hidden SET expires_at = now() WHERE viewer_id = '$_viewer'",
            );
            expect(await hiddenItemIds(), isEmpty);
            expect(await inField(), isFalse);
            expect(await stored(), hasLength(1));
            expect(await snapshot(), before);
          }
          await change('fieldUnhide');
          expect(await stored(), isEmpty);
          expect(await snapshot(), before);
          expect(await inField(), isFalse);
          expect(await hiddenItemIds(), isEmpty);
        },
      );
    }

    test(
      'a rejected Request stays out of the Field without being a hide',
      () async {
        await forwardToViewer();
        expect(await inField(), isTrue, reason: 'fixture: forwarded in');
        await reject();
        expect(await inField(), isFalse);
        expect(await hiddenItemIds(), isEmpty);
        final hidden = await authorItems('hidden');
        expect(hidden['items'] as List, isEmpty);
        expect((hidden['counts'] as Map)['hidden'], 0);
      },
    );

    test(
      'unhiding a Request that was hidden and then rejected empties the Hidden bucket',
      () async {
        await change('fieldHide');
        await forwardToViewer();
        await reject();
        expect(await inField(), isFalse, reason: 'fixture: rejected');
        await change('fieldUnhide');
        final hidden = await authorItems('hidden');
        expect(
          (hidden['items'] as List).map((row) => (row as Map)['id']),
          isNot(contains(_request)),
          reason: 'unhide must not leave the item hidden forever',
        );
        expect((hidden['counts'] as Map)['hidden'], 0);
        expect(await hiddenItemIds(), isNot(contains(_request)));
        // The rejection itself is a separate stance and still applies.
        expect(await inField(), isFalse);
      },
    );
  });

  group('Unhiding after read access is lost', () {
    test('is idempotent and removes the stored hide', () async {
      await change('fieldHide');
      await writer.execute('''
UPDATE public.beacon SET is_discoverable = false WHERE id = '$_request'
''');
      final readable = await writer.execute('''
SELECT public.beacon_can_read_content('$_request', '$_viewer')
''');
      expect(
        readable.single.single,
        isFalse,
        reason: 'fixture lost read access',
      );
      await change('fieldUnhide');
      final stored = await writer.execute('''
SELECT count(*)::int FROM public.field_hidden WHERE viewer_id = '$_viewer'
''');
      expect(stored.single.single, 0);
      // A repeat is still acknowledged and leaves nothing stored.
      await change('fieldUnhide');
      final repeated = await writer.execute('''
SELECT count(*)::int FROM public.field_hidden WHERE viewer_id = '$_viewer'
''');
      expect(repeated.single.single, 0);
      expect(await inField(), isFalse);
    });
  });

  group("A person's Closed tab includes the legacy closed status", () {
    test(
      'a Request stored as status 4 is counted and listed as closed',
      () async {
        // 4 is the pre-migration "pending review" value that BeaconStatus still
        // reads as closed and that the Field already lists when closed Requests
        // are on. The current schema forbids new rows with it, so the check is
        // lifted for this throwaway database to stand in for a legacy row, and
        // restored afterwards.
        await writer.execute(
          'ALTER TABLE public.beacon DROP CONSTRAINT beacon_status_range',
        );
        addTearDown(() async {
          await writer.execute(
            "DELETE FROM public.beacon WHERE id = '$_request'",
          );
          await writer.execute('''
ALTER TABLE public.beacon ADD CONSTRAINT beacon_status_range
  CHECK (status = ANY (ARRAY[0, 1, 2, 3, 5, 6, 7, 8]))
''');
        });
        await writer.execute('''
UPDATE public.beacon SET status = 4 WHERE id = '$_request'
''');
        await writer.execute('''
INSERT INTO public.beacon_participant
  (beacon_id, user_id, role, status, room_access)
VALUES ('$_request', '$_viewer', 6, 0, 3)
''');
        final readable = await writer.execute('''
SELECT public.beacon_can_read_content('$_request', '$_viewer')
''');
        expect(readable.single.single, isTrue, reason: 'fixture: readable');

        final closed = await authorItems('closed');
        expect(
          (closed['items'] as List).map((row) => (row as Map)['id']),
          [_request],
          reason: 'a legacy closed Request belongs to the Closed tab',
        );
        expect((closed['counts'] as Map)['closed'], 1);
        expect((closed['counts'] as Map)['active'], 0);

        final active = await authorItems('active');
        expect(active['items'], isEmpty);
      },
    );
  });
}
