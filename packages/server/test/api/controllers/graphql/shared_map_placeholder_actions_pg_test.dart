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
const _hide = 'phantomHide';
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

    test(
      'adding a visible owner’s entry reveals none of its details',
      () async {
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
        expect(await api.visiblePeers(_asker), contains(_owner));

        final reply = await api.act(_add, source);

        _error(reply, _add, const IdNotFoundException());
        for (final secret in [
          _name,
          'Private reminder',
          'private/anna.webp',
          '+12025550123',
        ]) {
          expect(jsonEncode(reply), isNot(contains(secret)));
        }
        expect(await fixture.entries(_asker), isEmpty);
        expect(await fixture.entries(_owner), [original]);
        expect(await fixture.privateDetails(source), privateDetails);
      },
    );

    for (final (mutation, label) in [
      (_add, 'Adding to my map'),
      (_invite, 'Inviting'),
      (_ask, 'Asking the owner to remove an entry'),
      (_hide, 'Hiding'),
    ]) {
      group(label, () {
        for (final condition in [
          'the owner is visible',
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
                case 'the owner is visible':
                  expect(await api.visiblePeers(_asker), contains(_owner));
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
              await api.expectNotShared(_asker, inaccessible);
              final before = await fixture.actionRows();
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
              expect(await fixture.actionRows(), before);
              if (mutation == _ask) {
                expect(await api.removalCards(_owner), isEmpty);
                expect(await api.removalCards(_asker), isEmpty);
              }
            },
          );
        }

        if (mutation == _add || mutation == _invite) {
          test(
            'a full map gets the same not-found answer, not the entry cap',
            () async {
              await fixture.seedEntries(_asker, count: _cap);
              final entries = await fixture.entries(_asker);
              expect(entries, hasLength(_cap));
              expect(entries, everyElement(containsPair('merged_at', null)));
              _error(
                await api.send(
                  _asker,
                  'mutation { phantomCreate(name: "One too many") }',
                ),
                'phantomCreate',
                const PhantomCapReachedException(),
              );

              final reply = await api.act(mutation, source);

              _error(reply, mutation, const IdNotFoundException());
              expect(await fixture.entries(_asker), entries);
              expect(await fixture.invitations(), isEmpty);
            },
          );
        }
      });
    }

    test(
      'an earlier removal request names its asker only to the owner',
      () async {
        await fixture.seedEntries(_asker);
        await fixture.seedEntries(_third);
        await fixture.storeRemovalRequest(_asker, source);

        await api.expectNotShared(_asker, source);
        await api.expectNotShared(_third, source);
        expect(await api.removalCards(_owner), [_card(source, _asker, 'Ivan')]);
        expect(await api.removalCards(_asker), isEmpty);
        expect(await api.removalCards(_third), isEmpty);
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

    Future<
      ({PgNotificationRecorder recorder, Future<void> Function(String) barrier})
    >
    listen() async {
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

      await recorder.drain(sendBarrier: barrier);
      return (recorder: recorder, barrier: barrier);
    }

    final ownerFieldUpdate = allOf(
      containsPair('entity', 'phantom'),
      containsPair('id', _owner),
      containsPair('event', 'update'),
      containsPair('user_ids', [_owner]),
    );

    test(
      'a refused removal request sends the owner no Field update',
      () async {
        final (:recorder, :barrier) = await listen();
        Iterable<Map<String, dynamic>> phantomMessages() => recorder.messages
            .where((message) => message['entity'] == 'phantom');

        // The recorder does see a change to the owner's Field.
        await fixture.seedEntries(_owner);
        await recorder.flush(sendBarrier: barrier);
        expect(phantomMessages(), [ownerFieldUpdate]);
        recorder.messages.clear();

        _error(
          await api.act(_ask, source),
          _ask,
          const IdNotFoundException(),
        );
        await recorder.flush(sendBarrier: barrier);
        expect(phantomMessages(), isEmpty);
        expect(await api.removalCards(_owner), isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );

    test(
      'an owner’s entry and tie changes notify only the owner',
      () async {
        expect(await api.visiblePeers(_asker), contains(_owner));
        final (:recorder, :barrier) = await listen();

        Future<Object?> change(
          String mutation,
          String arguments,
        ) async {
          final result = _result(
            await api.send(_owner, 'mutation { $mutation($arguments) }'),
            mutation,
          );
          await recorder.flush(sendBarrier: barrier);
          final messages = List.of(recorder.messages);
          recorder.messages.clear();
          final updates = messages.where((m) => m['entity'] == 'phantom');
          expect(updates, isNotEmpty, reason: mutation);
          expect(updates, everyElement(ownerFieldUpdate), reason: mutation);
          for (final message in messages) {
            for (final viewer in [_asker, _third]) {
              expect(
                message['user_ids'],
                anyOf(isNull, isNot(contains(viewer))),
                reason: '$mutation: $message',
              );
            }
          }
          return result;
        }

        final id = await change('phantomCreate', 'name: "Boris L."');
        await change('phantomUpdate', 'id: "$id", name: "Boris Lane"');
        await change(
          'phantomTieCreate',
          'fromId: "$_owner", toId: "$id", kind: "know_each_other"',
        );
        await change('phantomDelete', 'id: "$id"');

        final notified = await fixture.attentionRecipients();
        expect(notified, isNot(contains(_asker)));
        expect(notified, isNot(contains(_third)));
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );

    test(
      'refused removal requests use none of the asker’s allowance',
      () async {
        const limit = kPhantomRemovalRequestLimit;
        expect(limit, greaterThan(0));
        final more = await fixture.seedEntries(_owner, count: limit);
        final before = await fixture.actionRows();
        for (final id in [source, ...more]) {
          _error(
            await api.act(_ask, id),
            _ask,
            const IdNotFoundException(),
          );
        }
        expect(await fixture.actionRows(), before);
        expect(await api.removalCards(_owner), isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }, skip: skip);
}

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

  Future<Map<String, Object?>> _field(String viewer) async =>
      _result(
            await send(
              viewer,
              '{ constellationField { peers { id } foreignPhantoms { id } } }',
            ),
            'constellationField',
          )!
          as Map<String, Object?>;

  Future<List<Object?>> visiblePeers(String viewer) async => [
    for (final peer
        in ((await _field(viewer))['peers']! as List)
            .cast<Map<String, Object?>>())
      peer['id'],
  ];

  Future<void> expectNotShared(String viewer, String id) async {
    final snapshot = await _field(viewer);
    expect(snapshot['foreignPhantoms'], isEmpty);
    expect(jsonEncode(snapshot), isNot(contains(id)));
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

  /// Complete rows of every table an action on an entry could write.
  Future<Map<String, List<Object?>>> actionRows() async => {
    for (final table in [
      'phantom',
      'invitation',
      'phantom_shared_copy',
      'phantom_viewer_hide',
      'phantom_removal_request',
      'phantom_removal_request_quota',
      'complaint',
    ])
      table: [
        for (final row in await writer.execute(
          'SELECT to_jsonb(t)::text FROM public.$table t ORDER BY 1',
        ))
          row.single,
      ],
  };

  Future<void> storeRemovalRequest(String asker, String id) =>
      writer.executeWithOwnerScopes(
        [asker],
        Sql.named('''
INSERT INTO public.phantom_removal_request (asker_id, phantom_id)
VALUES (@asker, @id)
'''),
        parameters: {'asker': asker, 'id': id},
      );

  Future<List<Object?>> attentionRecipients() async => [
    for (final row in await writer.execute('''
SELECT account_id FROM public.attention_occurrence_recipient
UNION ALL
SELECT account_id FROM public.notification_outbox
'''))
      row.single,
  ];

  Future<List<Map<String, Object?>>> invitations() async => [
    for (final row in await writer.execute('''
SELECT id, user_id, phantom_id, invited_id, accepted_at
FROM public.invitation ORDER BY id
'''))
      row.toColumnMap(),
  ];
}
