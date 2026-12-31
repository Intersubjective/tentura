@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../budget/agent_budget_pg_fixture.dart' show AgentBudgetPgFixture;
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart'
    show expectPrivacyRefusal, privateNoteReason, savePrivateNote;
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';

Future<void> main() => registerPostTests('addressed_posts', (fixture) {
  late RequestPgFixture data;
  late String id;
  setUp(() async {
    data = fixture();
    id = await seedPost(data);
  });

  Future<http.Response> send(
    List<String> users, {
    String? target,
    String operation = 'publish-story',
    Map<String, String> notes = const {},
    bool? confirm,
  }) => data.call(publishTool, operation, {
    'post_id': target ?? id,
    'body': postBody,
    'recipient_ids': users,
    'notes': notes,
  }, confirm: confirm);

  Future<int> charged() async => (await AgentBudgetPgFixture(
    data.mcp.oauth,
  ).usage(data.grant)).values.fold<int>(0, (a, b) => a + b);

  Future<JsonObject> publish(
    List<String> users, {
    Map<String, String> notes = const {},
  }) async {
    final result = applied(await send(users, notes: notes));
    expect(result['post_id'], id);
    expect(result['root_message_id'], isNotEmpty);
    expect(result['expires_at'], isNotEmpty);
    final row = await postRow(data, id);
    expect(row['status'], BeaconStatus.open.smallintValue);
    expect(row['post_root_message_id'], result['root_message_id']);
    expect(
      row['expires_at'],
      DateTime.parse(result['expires_at']! as String).toUtc(),
    );
    return result;
  }

  Future<void> expectVisible(String viewer, JsonObject result) async {
    final post = (await expectSummaryParity(data, viewer, id)).gql;
    expect(post, containsPair('rootExcerpt', postBody));
    expect(post, containsPair('expiresAt', result['expires_at']));
    expect(await myPosts(data, viewer), contains(id));
  }

  test(
    'a proposed recipient sees no draft or delivery in either client until publication',
    () async {
      final reader = await peer(data, 'Reader');
      final saved = applied(
        await data.call(draftTool, 'save-first', {'body': postBody}),
      );
      id = saved['post_id']! as String;
      await expectPrivateDraft(data, id);
      await expectHidden(data, reader, id);
      final result = await publish([reader]);
      await expectVisible(reader, result);
      final token = await postReadToken(data, reader);
      final page = readToolOutput(await readTool(data, token, listTool, {}));
      expect(jsonRows(page['items']), [containsPair('post_id', id)]);
    },
  );

  test(
    'publishing delivers one root and routes each note only to its addressee',
    () async {
      final a = await peer(data, 'Alex');
      final b = await peer(data, 'Bea');
      final outsider = await peer(data, 'Chris');
      final notes = {a: 'Bring the poems', b: 'Bring the atlas'};
      final result = await publish([a, b], notes: notes);
      for (final reader in [data.owner, a, b]) {
        await expectVisible(reader, result);
      }
      await expectHidden(data, outsider, id);
      final edges = await data.mcp.oauth.query(
        '''
SELECT recipient_id, note FROM public.beacon_forward_edge
WHERE beacon_id = @id AND cancelled_at IS NULL
''',
        {'id': id},
      );
      expect(edges, hasLength(2));
      expect({for (final row in edges) row[0]: row[1]}, notes);
      final notifications = await data.mcp.oauth.query(
        'SELECT account_id FROM public.notification_outbox WHERE beacon_id = @id',
        {'id': id},
      );
      expect(notifications.map((row) => row.single), unorderedEquals([a, b]));
      final root = await data.mcp.oauth.query(
        '''
SELECT id, author_id, body, via_agent, via_agent_grant_id::text
FROM public.beacon_room_message
WHERE beacon_id = @id AND system_message_kind IS NULL
''',
        {'id': id},
      );
      expect(root.single.toList(), [
        result['root_message_id'],
        data.owner,
        postBody,
        true,
        data.grant.id,
      ]);
      expect(await charged(), 2);
    },
  );

  test('publishing to nobody leaves an author-only conversation', () async {
    final other = await peer(data, 'Other member');
    await expectVisible(data.owner, await publish([]));
    await expectHidden(data, other, id);
    expect(
      await effects(data, id),
      allOf(containsPair('edges', 0), containsPair('notifications', 0)),
    );
  });

  test(
    'published Posts never enter Request search under any status or an outsider’s Post list',
    () async {
      final reader = await peer(data, 'Reader');
      final outsider = await peer(data, 'Observer');
      final own = await seedPost(data, author: outsider);
      await publish([reader]);
      final control = await data.seed(published: true);
      for (final user in [data.owner, reader, outsider]) {
        final token = await postReadToken(data, user);
        for (final status in BeaconStatus.values.where(
          (s) => s != BeaconStatus.deleted,
        )) {
          final hits = await searchIds(data, token, {'status': status.name});
          expect(hits, isNot(contains(id)), reason: '$user / ${status.name}');
          if (user == data.owner && status == BeaconStatus.open) {
            expect(hits, contains(control));
          }
        }
      }
      await expectHidden(data, outsider, id, visibleIds: [own]);
    },
  );

  for (final phantom in [true, false]) {
    final kind = phantom ? 'a private contact' : 'a newly blocked peer';
    test(
      'a batch containing $kind is refused per item without even partial delivery',
      () async {
        final valid = await peer(data, 'Reader');
        final unavailable = phantom
            ? await PeopleReadPgFixture(
                data.mcp,
              ).createPhantom(data.owner, 'Private contact')
            : await peer(data, 'Blocked member');
        if (!phantom) await block(data, unavailable);
        final response = await send([valid, unavailable]);
        final refusal = denied(response);
        final items = jsonRows(
          refusal['items'] ?? refusal['skipped'] ?? refusal['refused'],
        );
        final failed = items.singleWhere(
          (item) => (item['recipient_id'] ?? item['id']) == unavailable,
        );
        expect(failed['reason'], matches(RegExp(r'^[a-z][a-z0-9_]*$')));
        expect(
          response.body,
          allOf(
            isNot(contains('Private contact')),
            isNot(contains('Blocked member')),
            isNot(contains('/invite/')),
          ),
        );
        await expectPrivateDraft(data, id);
        expect(await summary(data, valid, id), isNull);
        expect(await charged(), 0);
      },
    );
  }

  test(
    'replay and a fresh publish operation reuse the root, expiry and first delivery',
    () async {
      final reader = await peer(data, 'Reader');
      final first = await publish([reader]);
      final counts = await effects(data, id);
      expect(counts['edges'], 1);
      expect(counts['notifications'], 1);
      expect(counts['messages'], greaterThanOrEqualTo(1));
      expect(await charged(), 1);
      for (final operation in ['publish-story', 'publish-again']) {
        final replay = applied(await send([reader], operation: operation));
        for (final key in ['post_id', 'root_message_id', 'expires_at']) {
          expect(replay[key], first[key], reason: '$operation / $key');
        }
        expect(await effects(data, id), counts);
        expect(await charged(), 1);
        final roots = await data.mcp.oauth.query(
          '''
SELECT id FROM public.beacon_room_message
WHERE beacon_id = @id AND system_message_kind IS NULL
''',
          {'id': id},
        );
        expect(roots.single.single, first['root_message_id']);
      }
      final audit = await data.privacy.operations(data.grant, publishTool);
      expect(audit.where((row) => row[0] == 'publish-story').single[1], 'done');
    },
  );

  test(
    'the Post tool refuses phantom input and never returns personal links on replay',
    () async {
      final phantom = await getIt<PhantomCase>().create(
        ownerId: data.owner,
        name: 'Saved contact',
      );
      final before = await postRow(data, id);
      final beforeEffects = await effects(data, id);
      final invalid = await data.call(publishTool, 'invalid-phantom-audience', {
        'post_id': id,
        'body': postBody,
        'recipient_ids': <String>[],
        'phantom_recipient_ids': [phantom],
      });
      final wire = jsonDecode(invalid.body) as JsonObject;
      if (wire['error'] case final Map<Object?, Object?> error) {
        expect(error['code'], -32602, reason: invalid.body);
      } else {
        denied(invalid);
      }
      await expectPrivateDraft(data, id);
      expect(await postRow(data, id), before);
      expect(await effects(data, id), beforeEffects);

      Future<List<JsonObject>> handoverRows() async => [
        for (final (table, filter) in [
          ('invitation', 'phantom_id = @key'),
          ('phantom_pending_forward', 'beacon_id = @key'),
        ])
          for (final row in await data.mcp.oauth.query(
            'SELECT * FROM public.$table WHERE $filter ORDER BY id',
            {'key': table == 'invitation' ? phantom : id},
          ))
            row.toColumnMap(),
      ];
      expect(await handoverRows(), isEmpty);
      final published = requireJsonMap(
        await app(data, data.owner, '''
mutation { postPublish(id: "$id", body: ${jsonEncode(postBody)},
  recipientIds: [], phantomRecipientIds: ["$phantom"]) {
  beaconId rootMessageId phantomHandoverLinks { phantomId inviteUrl }
} }
''', 'postPublish'),
      );
      final queued = await handoverRows();
      expect(queued, hasLength(2));
      final code = queued.first['id']! as String;
      expect(published['phantomHandoverLinks'], [
        {'phantomId': phantom, 'inviteUrl': '/invite/$code'},
      ]);
      final publishedEffects = await effects(data, id);
      final replay = await send([], operation: 'replay-app-publication');
      final result = applied(replay);
      expect(result['post_id'], id);
      expect(result['root_message_id'], published['rootMessageId']);
      final response = jsonEncode(jsonDecode(replay.body));
      for (final secret in ['/invite/', code, phantom]) {
        expect(response, isNot(contains(secret)));
      }
      expect(await handoverRows(), queued);
      expect(await effects(data, id), publishedEffects);
    },
  );

  test(
    'publishing another author’s draft gives the missing Post refusal and writes nothing',
    () async {
      final author = await createPerson(data, 'Other writer');
      final other = await seedPost(data, author: author);
      final before = await postRow(data, other);
      final missing = denied(
        await send([], target: generateId('B'), operation: 'missing'),
      );
      expect(denied(await send([], target: other))['code'], missing['code']);
      expect(await postRow(data, other), before);
      expect((await effects(data, other))['messages'], 0);
    },
  );

  test(
    'confirmation binds the approved audience and rechecks access before delivery',
    () async {
      await data.privacy.setMode(data.grant, AgentConfirmMode.allOutward);
      final reader = await peer(data, 'Reader');
      final substitute = await peer(data, 'Substitute');
      expectConfirmationRequired(await send([reader]));
      await expectPrivateDraft(data, id);
      expect(
        denied(await send([substitute], confirm: true))['code'],
        'operation_id_reused',
      );
      await expectPrivateDraft(data, id);
      await block(data, reader);
      denied(await send([reader], confirm: true));
      await expectPrivateDraft(data, id);
      expect(await charged(), 0);
    },
  );

  test(
    'a grant revoked after the preview cannot confirm publication',
    () async {
      await data.privacy.setMode(data.grant, AgentConfirmMode.allOutward);
      final reader = await peer(data, 'Reader');
      expectConfirmationRequired(await send([reader]));
      await data.mcp.oauth.query(
        'UPDATE public.agent_grant SET revoked_at = clock_timestamp() '
        'WHERE id = @grant::uuid',
        {'grant': data.grant.id},
      );
      expectMcpUnauthenticated(await send([reader], confirm: true));
      await expectPrivateDraft(data, id);
      expect(await charged(), 0);
    },
  );

  test(
    'a publish beyond the outward budget cannot open the draft or notify anyone',
    () async {
      await data.mcp.oauth.query(
        '''
UPDATE public.agent_grant SET policy = jsonb_set(policy, '{daily_outward_budget}', '1'::jsonb)
WHERE id = @grant::uuid
''',
        {'grant': data.grant.id},
      );
      final a = await peer(data, 'Alex');
      final b = await peer(data, 'Bea');
      expect(denied(await send([a, b]))['code'], 'rate_limited');
      await expectPrivateDraft(data, id);
      expect(await charged(), 0);
    },
  );

  test(
    'private text in a recipient note requires confirmation without quoting the secret',
    () async {
      final reader = await peer(data, 'Reader');
      final person = await PeopleReadPgFixture(
        data.mcp,
      ).createPhantom(data.owner, 'Librarian');
      const note =
          'Remember that the courtyard is locked until the caretaker arrives.';
      await savePrivateNote(data.owner, PersonSubject.phantom(person), note);
      final excerpt = note.substring(9, 50);
      final response = await send(
        [reader],
        notes: {reader: 'For the meeting: $excerpt'},
      );
      expectPrivacyRefusal(response, privateNoteReason, [note, excerpt]);
      await expectPrivateDraft(data, id);
      expect(await charged(), 0);
    },
  );

  Future<void> attach(String name) => data.mcp.oauth.query(
    '''
INSERT INTO public.post_draft_attachment
  (beacon_id, kind, file_url, mime, size_bytes, file_name, position)
VALUES (@id, @kind, @key, 'application/pdf', 10, @name,
  (SELECT count(*) FROM public.post_draft_attachment WHERE beacon_id = @id))
''',
    {
      'id': id,
      'kind': BeaconRoomMessageAttachmentKind.file,
      'key': 'room_attachments/${name.hashCode}',
      'name': name,
    },
  );

  test(
    'a file added after the approval request is not published by that approval; a repeat of the approved call replays',
    () async {
      await data.privacy.setMode(data.grant, AgentConfirmMode.allOutward);
      final reader = await peer(data, 'Reader');
      await attach('plan.pdf');
      expectConfirmationRequired(await send([reader]));
      await attach('private.pdf');
      expect(
        denied(await send([reader], confirm: true))['code'],
        'operation_id_reused',
      );
      await expectPrivateDraft(data, id);
      expect(await charged(), 0);

      expectConfirmationRequired(await send([reader], operation: 'both'));
      final first = applied(
        await send([reader], operation: 'both', confirm: true),
      );
      expect(first, isNot(contains('attachment_ids')));
      final sent = await data.mcp.oauth.query(
        'SELECT file_name FROM public.beacon_room_message_attachment '
        'WHERE message_id = @root ORDER BY position',
        {'root': first['root_message_id']},
      );
      expect(sent.map((row) => row.single), ['plan.pdf', 'private.pdf']);
      final counts = await effects(data, id);
      expect(
        applied(await send([reader], operation: 'both', confirm: true)),
        first,
      );
      expect(await effects(data, id), counts);
      expect(await charged(), 1);
    },
  );

  test(
    'a file added after the call was checked stops the publication under the Post lock',
    () async {
      await attach('late.pdf');
      final publication = PostCase.forAgentPublication(
        getIt<PostCase>(),
        grantId: data.grant.id,
        clientMessageId: 'late-file',
        attachmentIds: const {},
      );
      await expectLater(
        publication.publish(
          authorId: data.owner,
          beaconId: id,
          body: postBody,
          recipientIds: const [],
          notes: const {},
          mentionUserIds: const [],
          mentionOffsets: const [],
          mentionLengths: const [],
        ),
        throwsA(isA<PostDraftChangedException>()),
      );
      expect((await postRow(data, id))['post_root_message_id'], isNull);
    },
  );

  test('private text in an attached file name requires confirmation', () async {
    final reader = await peer(data, 'Reader');
    final person = await PeopleReadPgFixture(
      data.mcp,
    ).createPhantom(data.owner, 'Librarian');
    const note =
        'Remember that the courtyard is locked until the caretaker arrives.';
    await savePrivateNote(data.owner, PersonSubject.phantom(person), note);
    final excerpt = note.substring(9, 50);
    await attach('$excerpt.pdf');
    expectPrivacyRefusal(await send([reader]), privateNoteReason, [
      note,
      excerpt,
    ]);
    await expectPrivateDraft(data, id);
  });

  test('a confirmed publication delivers only after approval', () async {
    await data.privacy.setMode(data.grant, AgentConfirmMode.allOutward);
    final reader = await peer(data, 'Reader');
    expectConfirmationRequired(await send([reader]));
    await expectPrivateDraft(data, id);
    final result = applied(await send([reader], confirm: true));
    await expectVisible(reader, result);
    expect(await charged(), 1);
  });
});
