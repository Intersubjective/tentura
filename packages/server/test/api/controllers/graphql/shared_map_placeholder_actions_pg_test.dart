@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts.dart' show kContextJwtKey;
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart'
    show kPhantomRemovalRequestLimit;
import 'package:tentura_server/env.dart' show Env;
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/link_proposal_confirm.dart';
import '../../../support/pg_notification_recorder.dart';
import '../../../support/session_database_di_harness.dart';

const _owner = 'Umapowner0001';
const _asker = 'Umapviewer001';
const _third = 'Umapviewer002';
const _name = 'Anna K.';
const _add = 'phantomAddToMyMap';
const _invite = 'phantomInviteFromShared';
const _ask = 'phantomRequestRemoval';
const _origin = 'http://127.0.0.1:2080';
const _cap = 200;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_SHARED_MAP_PLACEHOLDER_ACTIONS_TEST_DB',
    defaultNamePrefix: 'tentura_test_shared_map_actions',
  );
  final skip = await pgSkipReason(target);

  group('Actions on another person’s map entry', () {
    late _MapFixture fixture;
    late _MapApi api;
    late String source;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      fixture = _MapFixture(session.writer);

      final db = target.databaseEnv;
      final env = Env(
        environment: Environment.dev,
        serverUri: Uri.parse(_origin),
        publicOrigin: _origin,
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: db.pgHost,
        pgPort: db.pgPort,
        pgDatabase: db.pgDatabase,
        pgUsername: db.pgUsername,
        pgPassword: db.pgPassword,
        maxConnectionCount: 1,
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
      );
      await configureSessionDatabaseTestGraph(env);
      api = _MapApi(GraphqlController(env));
    });

    setUp(() async {
      await fixture.reset();
      source = (await fixture.seedEntries(_owner, emoji: '🌻')).single;
      await fixture.visibleOwners(_owner, [_asker, _third]);
      await fixture.visibleOwners(_asker, [_owner]);
      await fixture.visibleOwners(_third, [_owner]);
    });

    test('adding copies only the name into a new entry on my map', () async {
      await fixture.seedPrivateDetails(source);
      final original = (await fixture.entries(_owner)).single;
      final privateDetails = await fixture.privateDetails(source);
      expect(privateDetails[0], [containsPair('body', 'Private reminder')]);
      expect(privateDetails[1], [containsPair('owner_id', _owner)]);
      expect(privateDetails[2], [
        containsPair('object_key', 'private/anna.webp'),
      ]);
      expect(privateDetails[3], [containsPair('value', '+12025550123')]);
      expect(original, containsPair('emoji', '🌻'));
      await api.expectVisible(_asker, source, visible: true);

      final id = _result(await api.act(_add, source), _add);

      expect(id, matches(r'^PH[0-9a-f]{12}$'));
      expect(id, isNot(source));
      expect(await fixture.entries(_asker), [_entry(id)]);
      expect(await fixture.privateDetails(id! as String), const <List<Object?>>[
        [],
        [],
        [],
        [],
      ]);
      expect(await fixture.entries(_owner), [original]);
      expect(await fixture.privateDetails(source), privateDetails);
    });

    test('inviting creates my own entry and returns its open invite', () async {
      await api.expectVisible(_asker, source, visible: true);
      final original = await fixture.entries(_owner);
      expect(await fixture.invitations(), isEmpty);

      final code = _result(await api.act(_invite, source), _invite);

      expect(code, isA<String>().having((s) => s.isNotEmpty, 'nonempty', true));
      final newEntry = (await fixture.entries(_asker)).single;
      final id = newEntry['id'];
      expect(id, matches(r'^PH[0-9a-f]{12}$'));
      expect(id, isNot(source));
      expect(newEntry, _entry(id));
      expect(await fixture.entries(_owner), original);
      expect(await fixture.invitations(), [
        {
          'id': code,
          'user_id': _asker,
          'phantom_id': id,
          'invited_id': null,
          'accepted_at': null,
        },
      ]);
    });

    for (final (mutation, label) in [
      (_add, 'Adding to my map'),
      (_invite, 'Inviting'),
      (_ask, 'Asking the owner to remove an entry'),
    ]) {
      group(label, () {
        for (final condition in [
          'the owner is outside my visible set',
          'I blocked the owner',
          'the owner blocked me',
          'the entry is linked to an account',
          'the entry is already mine',
        ]) {
          test(
            'returns not found when $condition and leaves data unchanged',
            () async {
              var inaccessible = source;
              switch (condition) {
                case 'the owner is outside my visible set':
                  await fixture.visibleOwners(_asker, []);
                case 'I blocked the owner':
                  await fixture.block(_asker, _owner);
                case 'the owner blocked me':
                  await fixture.block(_owner, _asker);
                case 'the entry is linked to an account':
                  _result(
                    await api.send(
                      _owner,
                      '''
mutation {
  phantomLink(phantomId: "$source", userId: "$_third")
}
''',
                    ),
                    'phantomLink',
                  );
                  await confirmPendingLink(
                    (query, variables) => api.send(_third, query, variables),
                  );
                case 'the entry is already mine':
                  inaccessible = (await fixture.seedEntries(_asker)).single;
              }
              if (mutation == _ask) {
                // Both owner-card reads need an unrelated active entry.
                await fixture.seedEntries(_owner);
                await fixture.seedEntries(_asker);
              }
              await api.expectVisible(_asker, inaccessible, visible: false);
              final entries = await fixture.entries(_asker);
              final original = await fixture.entries(_owner);
              final missing = generateId('PH');

              final absent = await api.act(mutation, missing);
              final refused = await api.act(mutation, inaccessible);

              final missingError = _error(
                absent,
                mutation,
                const IdNotFoundException(),
              );
              final refusedError = _error(
                refused,
                mutation,
                const IdNotFoundException(),
              );
              expect(
                (refusedError['message']! as String).replaceAll(
                  inaccessible,
                  '',
                ),
                (missingError['message']! as String).replaceAll(missing, ''),
              );
              expect(await fixture.entries(_asker), entries);
              expect(await fixture.entries(_owner), original);
              expect(await fixture.invitations(), isEmpty);
              if (mutation == _ask) {
                expect(await api.removalCards(_owner), isEmpty);
                expect(await api.removalCards(_asker), isEmpty);
              }
            },
          );
        }

        if (mutation != _ask) {
          test(
            'uses the same 200-entry cap as adding a person by name',
            () async {
              await fixture.seedEntries(_asker, count: _cap);
              await api.expectVisible(_asker, source, visible: true);
              final entries = await fixture.entries(_asker);
              expect(entries, hasLength(_cap));
              expect(entries, everyElement(containsPair('merged_at', null)));
              final manual = await api.send(
                _asker,
                'mutation { phantomCreate(name: "One too many") }',
              );
              final expected = _error(
                manual,
                'phantomCreate',
                const PhantomCapReachedException(),
              );

              final reply = await api.act(mutation, source);

              final error = _error(
                reply,
                mutation,
                const PhantomCapReachedException(),
              );
              expect(error['message'], expected['message']);
              expect(await fixture.entries(_asker), entries);
              expect(await fixture.invitations(), isEmpty);
            },
          );
        }
      });
    }

    test(
      'a removal request names the asker and leaves the entry intact',
      () async {
        await api.expectVisible(_asker, source, visible: true);

        expect(_result(await api.act(_ask, source), _ask), isTrue);

        expect(await api.removalCards(_owner), [_card(source, _asker, 'Ivan')]);
        expect(await fixture.entries(_owner), [
          allOf(
            containsPair('id', source),
            containsPair('display_name', _name),
            containsPair('merged_at', null),
            containsPair('merged_user_id', null),
            containsPair('removal_requested_at', null),
          ),
        ]);
      },
    );

    test('only the owner can read a removal request card', () async {
      await fixture.seedEntries(_asker);
      await fixture.seedEntries(_third);
      await api.expectVisible(_third, source, visible: true);
      expect(_result(await api.act(_ask, source), _ask), isTrue);

      expect(await api.removalCards(_owner), [_card(source, _asker, 'Ivan')]);
      expect(await api.removalCards(_asker), isEmpty);
      expect(await api.removalCards(_third), isEmpty);
    });

    test(
      'only a newly committed removal request invalidates the owner’s Field',
      () async {
        await api.expectVisible(_asker, source, visible: true);
        await api.expectVisible(_third, source, visible: true);
        expect(await api.removalCards(_owner), isEmpty);

        final db = target.databaseEnv;
        final listener = await Connection.open(
          db.pgEndpoint,
          settings: db.pgEndpointSettings,
        );
        addTearDown(listener.close);
        await listener.execute('LISTEN entity_changes');
        final recorder = PgNotificationRecorder(
          listener.channels['entity_changes'],
        );
        addTearDown(recorder.cancel);

        Future<void> barrier(String token) async {
          await fixture.writer.execute(
            Sql.named("SELECT pg_notify('entity_changes', @payload)"),
            parameters: {
              'payload': jsonEncode({'entity': 'barrier', 'id': token}),
            },
          );
        }

        final ownerFieldUpdate = allOf(
          containsPair('entity', 'phantom'),
          containsPair('id', _owner),
          containsPair('event', 'update'),
          containsPair('user_ids', [_owner]),
        );
        Iterable<Map<String, dynamic>> phantomMessages() => recorder.messages
            .where((message) => message['entity'] == 'phantom');

        await recorder.drain(sendBarrier: barrier);
        final otherEntry = (await fixture.seedEntries(_owner)).single;
        await recorder.flush(sendBarrier: barrier);
        expect(phantomMessages(), [ownerFieldUpdate]);
        recorder.messages.clear();
        await api.expectVisible(_asker, otherEntry, visible: true);

        expect(_result(await api.act(_ask, source), _ask), isTrue);
        await recorder.flush(sendBarrier: barrier);
        final committedMessages = List.of(recorder.messages);
        recorder.messages.clear();

        final card = _card(source, _asker, 'Ivan');
        expect(await api.removalCards(_owner), [card]);
        expect(
          (await fixture.entries(_owner)).singleWhere(
            (entry) => entry['id'] == source,
          ),
          allOf(
            containsPair('display_name', _name),
            containsPair('emoji', '🌻'),
            containsPair('merged_at', null),
            containsPair('removal_requested_at', null),
          ),
        );

        expect(_result(await api.act(_ask, source), _ask), isTrue);
        await recorder.flush(sendBarrier: barrier);
        expect(phantomMessages(), isEmpty, reason: 'Duplicate request');
        recorder.messages.clear();

        final quota = await fixture.writer.executeWithOwnerScopes(
          [_asker],
          Sql.named('''
UPDATE public.phantom_removal_request_quota
SET request_count = @limit
WHERE asker_id = @asker
RETURNING request_count
'''),
          parameters: {'asker': _asker, 'limit': kPhantomRemovalRequestLimit},
        );
        expect(quota.single[0], kPhantomRemovalRequestLimit);
        await recorder.flush(sendBarrier: barrier);
        expect(phantomMessages(), isEmpty, reason: 'Quota-only update');
        recorder.messages.clear();

        _error(
          await api.act(_ask, otherEntry),
          _ask,
          const RateLimitedException(),
        );
        await recorder.flush(sendBarrier: barrier);
        expect(phantomMessages(), isEmpty, reason: 'Rate-limited request');
        expect(await api.removalCards(_owner), [card]);

        expect(
          committedMessages.where((message) => message['entity'] == 'phantom'),
          [ownerFieldUpdate],
          reason: 'The committed request must send exactly one Field update',
        );
        expect(
          committedMessages,
          everyElement(containsPair('user_ids', [_owner])),
        );
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );

    test('each asker has a separate removal request allowance', () async {
      expect(_result(await api.act(_ask, source), _ask), isTrue);
      const limit = kPhantomRemovalRequestLimit;
      expect(limit, greaterThan(0));
      final more = await fixture.seedEntries(_owner, count: limit);
      final otherOwnersEntry = (await fixture.seedEntries(_third)).single;
      await fixture.visibleOwners(_asker, [_owner, _third]);
      await api.expectVisible(_asker, otherOwnersEntry, visible: true);
      for (final id in more.take(limit - 1)) {
        expect(_result(await api.act(_ask, id), _ask), isTrue);
      }
      final accepted = [
        _card(source, _asker, 'Ivan'),
        for (final id in more.take(limit - 1)) _card(id, _asker, 'Ivan'),
      ];
      expect(await api.removalCards(_owner), unorderedEquals(accepted));

      _error(
        await api.act(_ask, more.last),
        _ask,
        const RateLimitedException(),
      );
      _error(
        await api.act(_ask, otherOwnersEntry),
        _ask,
        const RateLimitedException(),
      );

      expect(await api.removalCards(_owner), unorderedEquals(accepted));
      expect(await api.removalCards(_third), isEmpty);
      expect(
        _result(await api.act(_ask, more.last, actor: _third), _ask),
        isTrue,
      );
      expect(
        await api.removalCards(_owner),
        unorderedEquals([
          ...accepted,
          _card(more.last, _third, 'Mira'),
        ]),
      );
    }, timeout: const Timeout(Duration(seconds: 45)));
  }, skip: skip);
}

Matcher _entry(Object? id) => allOf(
  containsPair('id', id),
  containsPair('owner_id', _asker),
  containsPair('display_name', _name),
  containsPair('emoji', null),
  containsPair('merged_at', null),
);

Map<String, Object?> _card(String id, String who, String displayName) => {
  'id': id,
  'displayName': _name,
  'askerId': who,
  'askerDisplayName': displayName,
};

Object? _result(Map<String, Object?> payload, String field) {
  expect(payload['errors'], isNull, reason: jsonEncode(payload));
  expect(payload['data'], contains(field), reason: jsonEncode(payload));
  return (payload['data']! as Map<String, Object?>)[field];
}

Map<String, Object?> _error(
  Map<String, Object?> payload,
  String field,
  ExceptionBase exception,
) {
  expect(
    payload['errors'],
    [
      containsPair(
        'extensions',
        containsPair('code', '${exception.code.codeNumber}'),
      ),
    ],
    reason: jsonEncode(payload),
  );
  expect((payload['data'] as Map<String, Object?>?)?[field], isNull);
  return (payload['errors']! as List).single as Map<String, Object?>;
}

final class _MapApi {
  const _MapApi(this.controller);

  final GraphqlController controller;

  Future<Map<String, Object?>> send(
    String actor,
    String operation, [
    Map<String, Object?> variables = const {},
  ]) async {
    final response = await controller.handler(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/graphql'),
        headers: {'content-type': 'application/json'},
        context: {kContextJwtKey: JwtEntity(sub: actor)},
        body: jsonEncode({'query': operation, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }

  Future<Map<String, Object?>> act(
    String mutation,
    String id, {
    String actor = _asker,
  }) => send(actor, 'mutation { $mutation(id: "$id") }');

  Future<void> expectVisible(
    String viewer,
    String id, {
    required bool visible,
  }) async {
    const field = 'constellationField';
    final snapshot =
        _result(
              await send(viewer, '{ $field { foreignPhantoms { id } } }'),
              field,
            )!
            as Map<String, Object?>;
    final entry = contains(containsPair('id', id));
    expect(snapshot['foreignPhantoms'], visible ? entry : isNot(entry));
  }

  Future<List<Map<String, Object?>>> removalCards(String viewer) async {
    const field = 'constellationField';
    final snapshot =
        _result(
              await send(viewer, '''
{
  $field {
    phantoms {
      id
      displayName
      removalRequests { askerId askerDisplayName }
    }
  }
}
'''),
              field,
            )!
            as Map<String, Object?>;

    expect(
      snapshot['phantoms'],
      isNotEmpty,
      reason: 'Each viewer owns an entry',
    );
    return [
      for (final entry
          in (snapshot['phantoms']! as List).cast<Map<String, Object?>>())
        for (final request
            in (entry['removalRequests']! as List).cast<Map<String, Object?>>())
          {'id': entry['id'], 'displayName': entry['displayName'], ...request},
    ];
  }
}

final class _MapFixture {
  const _MapFixture(this.writer);

  final Connection writer;

  Future<void> reset() async {
    await writer.execute(
      'TRUNCATE public."user", public.person_visible_set_cache CASCADE',
    );
    await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$_owner', 'Vadim', 'pk-$_owner'),
       ('$_asker', 'Ivan', 'pk-$_asker'),
       ('$_third', 'Mira', 'pk-$_third')
''');
  }

  Future<void> visibleOwners(String viewer, List<String> owners) =>
      writer.execute(
        Sql.named('''
INSERT INTO public.person_visible_set_cache
    (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @viewer, @context,
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @owners::text[])
ON CONFLICT (viewer_id, ctx) DO UPDATE
SET mr_epoch = EXCLUDED.mr_epoch,
    trust_gen = EXCLUDED.trust_gen,
    peer_ids = EXCLUDED.peer_ids
'''),
        parameters: {
          'viewer': viewer,
          'context': kConstellationContext,
          'owners': owners,
        },
      );

  Future<void> block(String blocker, String blocked) =>
      writer.executeWithOwnerScopes(
        [blocker],
        Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocker)
'''),
        parameters: {'blocker': blocker, 'blocked': blocked},
      );

  Future<List<String>> seedEntries(
    String owner, {
    int count = 1,
    String? emoji,
  }) async {
    final ids = List.generate(count, (_) => generateId('PH'));
    await writer.executeWithOwnerScopes(
      [owner],
      Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name, emoji)
SELECT id, @owner, @name, @emoji FROM unnest(@ids::text[]) AS id
'''),
      parameters: {'ids': ids, 'owner': owner, 'name': _name, 'emoji': emoji},
    );
    return ids;
  }

  Future<void> seedPrivateDetails(String id) =>
      withPgOwnerScopes(writer, [_owner], (tx) async {
        final tag = generateId('PT');
        await tx.execute(
          Sql.named('''
INSERT INTO public.person_tag (id, owner_id, name, glyph, color, ord)
VALUES (@tag, @owner, 'Neighbours', 'T', 0, 0)
'''),
          parameters: {'tag': tag, 'owner': _owner},
        );
        await tx.execute(
          Sql.named('''
INSERT INTO public.phantom_tag_member (tag_id, owner_id, phantom_id, source)
VALUES (@tag, @owner, @id, 0)
'''),
          parameters: {'tag': tag, 'owner': _owner, 'id': id},
        );
        final subject = {'id': id, 'owner': _owner};
        await tx.execute(
          Sql.named('''
INSERT INTO public.person_note (owner_id, subject_phantom_id, body)
VALUES (@owner, @id, 'Private reminder')
'''),
          parameters: subject,
        );
        await tx.execute(
          Sql.named('''
INSERT INTO public.person_private_avatar
  (owner_id, subject_phantom_id, object_key, blurhash, width, height)
VALUES (@owner, @id, 'private/anna.webp', 'blurhash', 100, 100)
'''),
          parameters: subject,
        );
        await tx.execute(
          Sql.named('''
INSERT INTO public.phantom_contact_point (phantom_id, kind, value)
VALUES (@id, 'phone', '+12025550123')
'''),
          parameters: {'id': id},
        );
      });

  Future<List<List<Object?>>> privateDetails(String id) async {
    final rows = await writer.execute(
      Sql.named('''
SELECT
  ARRAY(SELECT to_jsonb(n)::text FROM public.person_note n
        WHERE subject_phantom_id = @id ORDER BY to_jsonb(n)::text),
  ARRAY(SELECT to_jsonb(t)::text FROM public.phantom_tag_member t
        WHERE phantom_id = @id ORDER BY to_jsonb(t)::text),
  ARRAY(SELECT to_jsonb(a)::text FROM public.person_private_avatar a
        WHERE subject_phantom_id = @id ORDER BY to_jsonb(a)::text),
  ARRAY(SELECT to_jsonb(c)::text FROM public.phantom_contact_point c
        WHERE phantom_id = @id ORDER BY to_jsonb(c)::text)
'''),
      parameters: {'id': id},
    );
    return [
      for (final column in rows.single)
        (column! as List).cast<String>().map(jsonDecode).toList(),
    ];
  }

  Future<List<Map<String, Object?>>> entries(String owner) async => [
    for (final row in await writer.execute(
      Sql.named(
        'SELECT * FROM public.phantom WHERE owner_id = @owner ORDER BY id',
      ),
      parameters: {'owner': owner},
    ))
      row.toColumnMap(),
  ];

  Future<List<Map<String, Object?>>> invitations() async => [
    for (final row in await writer.execute('''
SELECT id, user_id, phantom_id, invited_id, accepted_at
FROM public.invitation ORDER BY id
'''))
      row.toColumnMap(),
  ];
}
