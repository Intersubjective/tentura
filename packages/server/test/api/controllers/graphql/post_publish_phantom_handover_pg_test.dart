@Tags(['pg', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts.dart' show kContextJwtKey;
import 'package:tentura_server/domain/entity/fcm_message_entity.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/forward/forward_constants.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/domain/port/fcm_remote_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/util/contact_match_key_ring.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/owner_graph_contention.dart';
import '../../../support/post_publish_pg_support.dart';
import '../../../support/session_database_di_harness.dart';

typedef _Json = Map<String, Object?>;

final _author = postPublishAuthor(0);
final _other = postPublishAuthor(1);
final _joiner = postPublishAuthor(2);
final _post = postPublishId('warm', 0);
final _body = postPublishBody(0);
const _account = postPublishRecipient;
const _notSupplied = Object();
const _tables = [
  'beacon',
  'phantom',
  'phantom_merge_job',
  'invitation',
  'phantom_pending_forward',
  'beacon_forward_edge',
  'beacon_participant',
  'beacon_room_message',
  'notification_outbox',
];

enum _Refusal {
  foreign("another author's contact", '1002'),
  unknown('an unknown contact', '1002'),
  linked('an already linked contact', '1002'),
  joining('a contact whose acceptance is still processing', '1007'),
  repeated('a repeated contact', '1001'),
  overLimit('an audience of 51 contacts', '1001'),
  oversizedNote('a phantom note over the character limit', '1004');

  const _Refusal(this.label, this.code);
  final String label;
  final String code;
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_HANDOVER_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_handover',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);
  group('Post publication hands personal links back only to the author', () {
    late Connection writer;
    late _PublishApi api;
    final email = _RecordingEmail();
    final push = _RecordingPush();

    setUpAll(() async {
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
      );
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      await enforceOwnerScope(session);
      writer = session.writer;
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      getIt
        ..registerSingleton<PhantomMergeWakePort>(
          const PhantomMergeWakePort.disabled(),
        )
        ..registerSingleton<EmailSenderPort>(email)
        ..registerSingleton<FcmRemoteRepositoryPort>(push);
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      expect(getIt<EmailSenderPort>(), same(email));
      expect(getIt<FcmRemoteRepositoryPort>(), same(push));
      api = _PublishApi(GraphqlController(target.databaseEnv).handler);
    });

    setUp(() async {
      await seedPostPublishFixture(writer);
      email.calls.clear();
      push.calls.clear();
    });

    Future<String> contact(String name, {String? owner}) =>
        getIt<PhantomCase>().create(ownerId: owner ?? _author, name: name);
    Future<String> contactWithEmail(String name, String address) async {
      final id = await contact(name);
      final hash = ContactMatchKeyRing.parse(
        '1:post-handover-fixture',
      ).hashNormalizedEmailForWrite(address);
      await writer.executeWithOwnerScopes(
        [_author],
        Sql.named('''
INSERT INTO public.phantom_contact_point (phantom_id, kind, value, match_hmac, hmac_key_version)
VALUES (@phantom, 'email', @address, @hash, @version)
'''),
        parameters: {
          'phantom': id,
          'address': address,
          'hash': Uint8List.fromList(hash.digest.bytes),
          'version': hash.version,
        },
      );
      return id;
    }

    Future<String> saveInvite(String id, {bool rotate = false}) =>
        getIt<PhantomCase>().saveInvite(
          ownerId: _author,
          id: id,
          rotate: rotate,
        );
    Future<void> accept(String code) async => expect(
      await getIt<InvitationCase>().acceptAsExisting(
        code: code,
        userId: _joiner,
      ),
      InviteAcceptance.accepted,
    );
    Future<List<_Json>> select(
      String sql, [
      Map<String, Object?>? params,
    ]) async => [
      for (final row in await writer.execute(
        params == null ? sql : Sql.named(sql),
        parameters: params,
      ))
        row.toColumnMap(),
    ];
    Future<List<_Json>> postRows(String table, [String columns = '*']) =>
        select('SELECT $columns FROM public.$table WHERE beacon_id = @post', {
          'post': _post,
        });
    Future<_Json> post() async => (await select(
      'SELECT status, post_root_message_id FROM public.beacon WHERE id = @post',
      {'post': _post},
    )).single;
    Future<Map<String, List<_Json>>> snapshot() async => {
      for (final table in _tables)
        table: await select(
          'SELECT t.*, t.xmin::text AS row_version '
          'FROM public.$table t ORDER BY row_to_json(t)::text',
        ),
    };
    Future<Map<String, String>> liveInvites(List<String> ids) async {
      final rows = await select(
        'SELECT id, phantom_id, user_id, invited_id '
        'FROM public.invitation',
      );
      expect(
        rows.map((row) => row['phantom_id']),
        unorderedEquals(ids),
        reason: 'Exactly one invitation per contact, with no extra invitations',
      );
      for (final row in rows) {
        expect(row['user_id'], _author);
        expect(row['invited_id'], isNull);
        expect(row['id'], isNotEmpty);
      }
      return {
        for (final row in rows)
          row['phantom_id']! as String: row['id']! as String,
      };
    }

    Future<void> expectOpenWithRoot(_Json result) async {
      expect(result['beaconId'], _post);
      expect(
        result['rootMessageId'],
        isA<String>().having((id) => id, 'root id', isNotEmpty),
      );
      expect(await post(), {
        'status': 0,
        'post_root_message_id': result['rootMessageId'],
      });
      final messages = await postRows(
        'beacon_room_message',
        'id, author_id, body, system_message_kind',
      );
      expect(messages.where((row) => row['system_message_kind'] == null), [
        {
          'id': result['rootMessageId'],
          'author_id': _author,
          'body': _body,
          'system_message_kind': null,
        },
      ]);
    }

    Future<void> expectPending(Map<String, String> notes) async {
      expect(
        await postRows(
          'phantom_pending_forward',
          'phantom_id, sender_id, note, state',
        ),
        unorderedEquals([
          for (final entry in notes.entries)
            {
              'phantom_id': entry.key,
              'sender_id': _author,
              'note': entry.value,
              'state': 'pending',
            },
        ]),
      );
    }

    Future<void> expectAccountDelivery({required bool delivered}) async {
      expect(
        await postRows('beacon_forward_edge', 'sender_id, recipient_id'),
        delivered
            ? [
                {'sender_id': _author, 'recipient_id': _account},
              ]
            : isEmpty,
      );
      final participants = await postRows(
        'beacon_participant',
        'user_id, role',
      );
      expect(
        participants
            .where((row) => row['role'] == 6)
            .map((row) => row['user_id']),
        delivered ? [_account] : isEmpty,
      );
      expect(
        await postRows(
          'notification_outbox',
          "account_id, presentation_payload ->> 'eventType' AS event",
        ),
        delivered
            ? [
                {'account_id': _account, 'event': 'relayReceived'},
              ]
            : isEmpty,
      );
    }

    Future<void> expectDraftRefusal(
      Future<_Json> Function() call,
      String code,
    ) async {
      final before = await snapshot();
      expect(await post(), {'status': 3, 'post_root_message_id': null});
      _expectRefused(await call(), code);
      expect(await snapshot(), before);
    }

    test(
      'a phantom-only Post queues both notes and reuses an existing personal link without sending invitations',
      () async {
        final a = await contact('First saved recipient');
        final b = await contactWithEmail(
          'Second saved recipient',
          'second@example.test',
        );
        final existing = await saveInvite(a);
        email.calls.clear();
        push.calls.clear();
        final result = _success(
          await api.publish(phantoms: [a, b], notes: {a: 'for you'}),
        );
        await expectOpenWithRoot(result);
        final codes = await liveInvites([a, b]);
        expect(codes[a], existing);
        _expectLinks(result, codes);
        await expectPending({a: 'for you', b: ''});
        await expectAccountDelivery(delivered: false);
        expect(email.calls, isEmpty);
        expect(push.calls, isEmpty);
      },
    );

    test(
      'a mixed Post queues a personal handover and delivers only the account notification',
      () async {
        final phantom = await contactWithEmail(
          'Saved recipient',
          'mixed@example.test',
        );
        final result = _success(
          await api.publish(accounts: [_account], phantoms: [phantom]),
        );
        await expectOpenWithRoot(result);
        _expectLinks(result, await liveInvites([phantom]));
        await expectPending({phantom: ''});
        await expectAccountDelivery(delivered: true);
        expect(
          email.calls,
          isEmpty,
          reason: 'Publication does not directly send invitation email',
        );
        expect(
          push.calls,
          isEmpty,
          reason:
              'Publication queues account notifications, not invitation pushes',
        );
      },
    );

    for (final (label, argument) in <(String, Object?)>[
      ('omitted', _notSupplied),
      ('null', null),
      ('empty', const <String>[]),
    ]) {
      test(
        'an account-only Post has no handover links with a $label phantom list',
        () async {
          final result = _success(
            await api.publish(accounts: [_account], phantoms: argument),
          );
          await expectOpenWithRoot(result);
          _expectLinks(result, {});
          await expectAccountDelivery(delivered: true);
          await expectPending({});
          expect(await liveInvites([]), isEmpty);
        },
      );
    }

    test(
      'the released client document still publishes an account Post without requesting handovers',
      () async {
        final document = File(
          '../client/lib/features/beacon/data/gql/post_publish.graphql',
        ).readAsStringSync();
        // Keep a released-client document even when the current client opts in.
        final legacy =
            document.contains('phantomRecipientIds') ||
                document.contains('phantomHandoverLinks')
            ? _releasedDocument
            : document;
        final result = _success(
          await api.request(legacy, {
            'id': _post,
            'body': _body,
            'recipientIds': [_account],
            'forwardPolicy': 0,
          }, _author),
        );
        expect(
          result.keys,
          unorderedEquals(['beaconId', 'rootMessageId', 'expiresAt']),
        );
        expect(result['expiresAt'], isNotEmpty);
        await expectOpenWithRoot(result);
        await expectAccountDelivery(delivered: true);
        await expectPending({});
        expect(await liveInvites([]), isEmpty);
        // A newer client can replay that very publication and gets no handover.
        final before = await snapshot();
        final replay = _success(await api.publish(accounts: [_account]));
        _expectLinks(replay, {});
        expect(replay['rootMessageId'], result['rootMessageId']);
        expect(await snapshot(), before);
      },
    );

    test(
      'putting an owned phantom in the account list refuses the entire draft',
      () async {
        final id = await contact('Not an account');
        await expectDraftRefusal(
          () => api.publish(accounts: [_account, id]),
          '1102',
        );
        final result = _success(
          await api.publish(accounts: [_account], phantoms: [id]),
        );
        _expectLinks(result, await liveInvites([id]));
      },
    );

    test(
      'putting an account in the phantom list refuses the entire draft',
      () async {
        final id = await contact('A saved recipient');
        await expectDraftRefusal(
          () => api.publish(accounts: [_account], phantoms: [id, _account]),
          '1002',
        );
      },
    );

    for (final (label, caller) in [
      ('a different account', _other),
      ('no session', null),
    ]) {
      test(
        '$label cannot publish the draft or read its committed links',
        () async {
          final phantom = await contact('Author’s contact');
          Future<_Json> unauthorized() =>
              api.publish(phantoms: [phantom], caller: caller);
          await expectDraftRefusal(unauthorized, '1102');
          final result = _success(await api.publish(phantoms: [phantom]));
          _expectLinks(result, await liveInvites([phantom]));
          final before = await snapshot();
          _expectRefused(await unauthorized(), '1102');
          expect(await snapshot(), before);
        },
      );
    }

    for (final refusal in _Refusal.values) {
      test(
        '${refusal.label} refuses the entire audience with code ${refusal.code}',
        () async {
          final valid = await contact('Valid saved recipient');
          final notes = <String, String>{};
          final ids = [valid];
          switch (refusal) {
            case _Refusal.foreign:
              ids.add(await contact('Someone else’s contact', owner: _other));
            case _Refusal.unknown:
              ids.add(generateId('PH'));
            case _Refusal.linked:
              final id = await contact('Already linked');
              expect(
                await getIt<PhantomMergeCase>().merge(
                  ownerId: _author,
                  phantomId: id,
                  userId: _joiner,
                  origin: PhantomMergeOrigin.manualLink.code,
                ),
                isA<PhantomMerged>(),
              );
              ids.add(id);
            case _Refusal.joining:
              final id = await contact('Currently joining');
              await accept(await saveInvite(id));
              ids.add(id);
            case _Refusal.repeated:
              ids.add(valid);
            case _Refusal.overLimit:
              for (var i = 0; i < 50; i++) {
                ids.add(await contact('Saved recipient $i'));
              }
            case _Refusal.oversizedNote:
              final id = await contact('Recipient with a large note');
              ids.add(id);
              notes[id] = 'x' * (kForwardNoteMaxLength + 1);
          }
          await expectDraftRefusal(
            () =>
                api.publish(accounts: [_account], phantoms: ids, notes: notes),
            refusal.code,
          );
        },
      );
    }

    test(
      'a root insert failure exposes no handover and rolls back delivery before retry',
      () async {
        final a = await contact('First saved recipient');
        final b = await contact('Second saved recipient');
        final before = await snapshot();
        await writer.execute('''
CREATE FUNCTION public.refuse_handover_root() RETURNS trigger LANGUAGE plpgsql AS \$\$
BEGIN
  IF NEW.beacon_id = '$_post' AND NEW.system_message_kind IS NULL THEN
    RAISE EXCEPTION 'injected Post root failure' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
\$\$
''');
        await writer.execute('''
CREATE TRIGGER refuse_handover_root AFTER INSERT ON public.beacon_room_message
FOR EACH ROW EXECUTE FUNCTION public.refuse_handover_root()
''');
        Future<_Json> send() => api.publish(phantoms: [a, b]);
        try {
          _expectRefused(await send());
          expect(await post(), {
            'status': 0,
            'post_root_message_id': null,
          }, reason: 'The failure was in delivery, after opening the Post');
          final failed = await snapshot();
          for (final table in _tables.where((t) => t != 'beacon')) {
            expect(failed[table], before[table], reason: table);
          }
        } finally {
          await writer.execute(
            'DROP TRIGGER refuse_handover_root ON public.beacon_room_message',
          );
          await writer.execute('DROP FUNCTION public.refuse_handover_root()');
        }
        final retry = _success(await send());
        await expectOpenWithRoot(retry);
        _expectLinks(retry, await liveInvites([a, b]));
        await expectPending({a: '', b: ''});
        await expectAccountDelivery(delivered: false);
      },
    );

    test(
      'replay keeps the committed audience and returns only its current live links',
      () async {
        final retained = await contact('Link will rotate');
        final revoked = await contact('Link will be revoked');
        final accepted = await contact('Link will be accepted');
        final different = await contact('Not originally selected');
        final original = [retained, revoked, accepted];
        final result = _success(await api.publish(phantoms: original));
        final codes = await liveInvites(original);
        _expectLinks(result, codes);
        await expectOpenWithRoot(result);
        await expectPending({for (final id in original) id: ''});

        Future<void> expectReplay(
          Object? argument,
          Map<String, String> links,
        ) async {
          final before = await snapshot();
          final replay = _success(await api.publish(phantoms: argument));
          expect(replay['beaconId'], result['beaconId']);
          expect(replay['rootMessageId'], result['rootMessageId']);
          _expectLinks(replay, links);
          expect(await snapshot(), before);
        }

        await expectReplay(original, codes);
        await expectReplay(_notSupplied, codes);
        await expectReplay([different], codes);
        final rotated = await saveInvite(retained, rotate: true);
        expect(rotated, isNot(codes[retained]));
        await expectReplay(original, {...codes, retained: rotated});
        expect(
          await getIt<InvitationCase>().delete(
            invitationId: codes[revoked]!,
            userId: _author,
          ),
          isTrue,
        );
        await expectReplay(original, {
          retained: rotated,
          accepted: codes[accepted]!,
        });
        await accept(codes[accepted]!);
        await expectReplay(original, {retained: rotated});
        await writer.execute(
          Sql.named('''
UPDATE public.beacon SET expires_at = now() - interval '1 minute' WHERE id = @post
'''),
          parameters: {'post': _post},
        );
        await expectReplay(original, {});
      },
    );
  }, skip: skip);
}

_Json _success(_Json payload) {
  expect(payload['errors'], anyOf(isNull, isEmpty), reason: '$payload');
  final data = payload['data'];
  expect(
    data,
    isA<Map<Object?, Object?>>().having(
      (m) => m['postPublish'],
      'postPublish',
      isA<Map<Object?, Object?>>(),
    ),
  );
  return (data! as _Json)['postPublish']! as _Json;
}

void _expectLinks(_Json result, Map<String, String> codes) {
  expect(
    result['phantomHandoverLinks'],
    unorderedEquals([
      for (final entry in codes.entries)
        {'phantomId': entry.key, 'inviteUrl': '/invite/${entry.value}'},
    ]),
  );
  for (final row in (result['phantomHandoverLinks']! as List).cast<_Json>()) {
    final url = row['inviteUrl']! as String;
    expect(Uri.parse(url).hasQuery, isFalse);
    expect(url, isNot(contains(_post)));
    expect(url, isNot(contains(_body)));
  }
}

void _expectRefused(_Json payload, [String? code]) {
  expect(
    payload['errors'],
    isA<List<Object?>>().having((list) => list, 'errors', isNotEmpty),
    reason: '$payload',
  );
  if (code != null) {
    final error = (payload['errors']! as List).first as _Json;
    expect(error['extensions'], containsPair('code', code), reason: '$payload');
  }
  expect(payload['data'], anyOf(isNull, containsPair('postPublish', isNull)));
  expect(jsonEncode(payload), isNot(contains('/invite/')));
}

class _PublishApi {
  const _PublishApi(this.handler);
  final Handler handler;

  Future<_Json> publish({
    List<String> accounts = const [],
    Object? phantoms = _notSupplied,
    Map<String, String> notes = const {},
    Object? caller = _notSupplied,
  }) => request(
    '''
mutation PublishPost(\$id: String!, \$body: String!, \$accounts: [String!],
    \$notes: String${identical(phantoms, _notSupplied) ? '' : r', $phantoms: [String!]'} ) {
  postPublish(id: \$id, body: \$body, recipientIds: \$accounts, notes: \$notes,
    forwardPolicy: 0${identical(phantoms, _notSupplied) ? '' : r', phantomRecipientIds: $phantoms'}) {
    beaconId rootMessageId expiresAt phantomHandoverLinks { phantomId inviteUrl }
  }
}
''',
    {
      'id': _post,
      'body': _body,
      'accounts': accounts,
      'notes': jsonEncode(notes),
      if (!identical(phantoms, _notSupplied)) 'phantoms': phantoms,
    },
    identical(caller, _notSupplied) ? _author : caller as String?,
  );

  Future<_Json> request(
    String document,
    _Json variables,
    String? caller,
  ) async {
    final response = await handler(
      Request(
        'POST',
        Uri.parse('http://localhost/api/v2/graphql'),
        headers: {'content-type': 'application/json'},
        context: {if (caller != null) kContextJwtKey: JwtEntity(sub: caller)},
        body: jsonEncode({'query': document, 'variables': variables}),
      ),
    );
    return jsonDecode(await response.readAsString()) as _Json;
  }
}

const _releasedDocument = r'''
mutation PostPublish($id: String!, $body: String!, $recipientIds: [String!], $forwardPolicy: Int!) {
  postPublish(id: $id, body: $body, recipientIds: $recipientIds, forwardPolicy: $forwardPolicy) {
    beaconId rootMessageId expiresAt
  }
}
''';

class _RecordingEmail implements EmailSenderPort {
  final calls = <Invocation>[];

  @override
  Future<void> noSuchMethod(Invocation invocation) async {
    calls.add(invocation);
  }
}

class _RecordingPush implements FcmRemoteRepositoryPort {
  final calls = <FcmNotificationEntity>[];

  @override
  Future<List<Exception>> sendChatNotification({
    required Iterable<String> fcmTokens,
    required FcmNotificationEntity message,
  }) async {
    calls.add(message);
    return [];
  }
}
