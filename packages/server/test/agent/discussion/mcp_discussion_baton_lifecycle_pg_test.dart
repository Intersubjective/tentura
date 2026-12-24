@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../../support/pg_notification_recorder.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import 'mcp_discussion_baton_fixture.dart';

Future<void> main() => BatonRoom.register('baton_lifecycle', (fixture) {
  late BatonRoom room;
  late DiscussionPgFixture author;
  setUp(() {
    room = fixture();
    author = room.author;
  });

  test(
    'an admitted author asks two tiers exactly once across retries',
    () async {
      final baton = await room.create();
      final item = await author.message(baton.message);
      expect(item['body'], readText(ask, by: 'self'));
      expect(item['authorId'], author.caller);
      final view = await author.view(baton);
      expect(view['status'], 'collecting');
      expect(view['viewerRole'], 'author');
      expect(
        view['candidates'],
        unorderedEquals([
          answerRow(room.a.caller, 1, 'waiting'),
          answerRow(room.b.caller, 2, 'waiting'),
        ]),
      );
      final stored = (await author.messages()).single;
      expect(stored['id'], baton.message);
      expect(stored['author_id'], author.caller);
      expect(stored['via_agent'], isTrue);
      expect(stored['via_agent_grant_id'], author.data.grant.id);
      expect(
        await room.recipients(baton, 'batonAsked'),
        unorderedEquals([room.a.caller, room.b.caller]),
      );
      final before = await room.effects();
      expect(await room.create(), baton);
      expect(await room.effects(), before);
      expect(
        await author.data.privacy.operations(author.data.grant, discussionAct),
        hasLength(1),
      );
    },
  );

  test(
    'confirmation defers the ask and the approved ask spends one outward unit',
    () async {
      final data = author.data;
      await data.privacy.setMode(data.grant, AgentConfirmMode.allOutward);
      await room.api.oauth.query(
        '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{daily_outward_budget}', '1'::jsonb)
WHERE id = @grant::uuid
''',
        {'grant': data.grant.id},
      );
      final before = await room.effects();
      final pending = expectConfirmationRequired(
        await author.act('baton_create', 'confirm-drive', room.proposal),
      );
      expect(await room.effects(), before);
      final baton = createdBaton(
        await data.call(discussionAct, pending, {
          'request_id': room.request,
          'action': 'baton_create',
          ...room.proposal,
        }, confirm: true),
      );
      expect((await author.view(baton))['status'], 'collecting');
      expect(
        await room.recipients(baton, 'batonAsked'),
        unorderedEquals([room.a.caller, room.b.caller]),
      );
      await data.privacy.setMode(data.grant, AgentConfirmMode.negativeOnly);
      await room.refuse(
        author,
        'baton_create',
        'second-trip',
        room.proposal,
        code: 'rate_limited',
      );
    },
  );

  test('the ask can use the full Discussion message length', () async {
    final body = 'a' * kMaxRoomMessageBodyLength;
    final baton = await room.create(fields: {...room.proposal, 'body': body});
    expect((await author.message(baton.message))['body'], readText(body));
  });

  for (final update in [false, true]) {
    final action = update ? 'baton_update' : 'baton_create';
    test(
      '$action rejects invalid asks atomically and accepts a corrected list with default tier',
      () async {
        final existing = update ? await room.createInApp() : null;
        final a = candidate(room.a.caller, 1);
        final outsider = await room.people.createUser('Outside');
        final thirteen = [
          a,
          candidate(room.b.caller, 2),
          for (var i = 0; i < 11; i++)
            candidate(await room.admit('Driver $i'), 1),
        ];
        final corrected = <String, Object?>{
          'baton_id': ?existing?.id,
          'body': 'Bring a van?',
          'candidates': [candidate(room.a.caller)],
        };
        for (final entry in <String, List<JsonObject>>{
          'empty': [],
          'too-many': thirteen,
          'duplicate': [a, candidate(room.a.caller, 2)],
          'self': [a, candidate(author.caller, 1)],
          'outsider': [a, candidate(outsider, 1)],
          'too-low': [candidate(room.a.caller, 0)],
          'too-high': [candidate(room.a.caller, 4)],
        }.entries) {
          await room.refuse(author, action, entry.key, {
            ...corrected,
            'candidates': entry.value,
          }, code: invalidAction);
        }
        await room.refuse(author, action, 'blank', {
          ...corrected,
          'body': '  ',
        }, code: invalidAction);
        final response = await author.act(action, 'corrected', corrected);
        if (update) expectPerformed(response);
        final baton = existing ?? createdBaton(response);
        expect((await author.view(baton))['candidates'], [
          answerRow(room.a.caller, 1, 'waiting'),
        ]);
        expect(
          (await author.message(baton.message))['body'],
          readText('Bring a van?'),
        );
      },
    );
  }

  test(
    'editing in place keeps answers, removes former candidates and asks only additions',
    () async {
      final c = await room.admit('Cam Lee');
      final baton = await room.createInApp();
      await room.a.answer(baton);
      final original = await room.receipts(baton, 'batonAsked');
      expect(original.values, unorderedEquals([room.a.caller, room.b.caller]));
      const friday = 'Who can drive on Friday?';
      expectPerformed(
        await author.act('baton_update', 'friday', {
          'baton_id': baton.id,
          'body': friday,
          'candidates': [candidate(room.a.caller, 3), candidate(c, 1)],
        }),
      );
      expect((await author.message(baton.message))['body'], readText(friday));
      expect(
        (await author.view(baton))['candidates'],
        unorderedEquals([
          answerRow(room.a.caller, 3, 'can_help'),
          answerRow(c, 1, 'waiting'),
        ]),
      );
      expect(await room.b.view(baton), {
        'id': baton.id,
        'status': 'collecting',
        'viewerRole': 'observer',
      });
      final updated = await room.receipts(baton, 'batonAsked');
      for (final entry in original.entries) {
        expect(updated, containsPair(entry.key, entry.value));
      }
      final added = updated.keys.toSet().difference(original.keys.toSet());
      expect(added.map((id) => updated[id]), [c]);
    },
  );

  test('an ask cancelled in the app cannot be rewritten through MCP', () async {
    final baton = await room.createInApp();
    await getIt<RoomBatonCase>().cancel(
      actorId: author.caller,
      batonId: baton.id,
    );
    final closed = await author.view(baton);
    expect(closed['status'], 'cancelled');
    await room.refuse(author, 'baton_update', 'rewrite-cancelled', {
      'baton_id': baton.id,
      'body': 'Different trip',
      'candidates': [candidate(room.b.caller, 3)],
    });
    expect(await author.view(baton), closed);
  });

  test('a taken ask cannot be rewritten', () async {
    final baton = await room.create();
    await room.a.answer(baton);
    expectPerformed(
      await author.act('baton_select', 'choose', {
        'baton_id': baton.id,
        'user_id': room.a.caller,
      }),
    );
    await room.refuse(author, 'baton_update', 'rewrite', {
      ...room.proposal,
      'baton_id': baton.id,
      'body': 'Different trip',
    });
    expect((await author.view(baton))['status'], 'taken');
  });

  test(
    'cancellation refreshes other members and permanently closes the ask without a taker',
    () async {
      final baton = await room.createInApp();
      await room.a.answer(baton);
      final db = room.api.oauth;
      await db.writer.execute('LISTEN entity_changes');
      final recorder = PgNotificationRecorder(
        db.writer.channels['entity_changes'],
      );
      addTearDown(() async {
        await recorder.cancel();
        await db.writer.execute('UNLISTEN entity_changes');
      });
      final target = {'baton_id': baton.id};
      final before = await room.effects();
      expectConfirmationRequired(
        await author.act('baton_cancel', 'cancel', target),
      );
      expect(await room.effects(), before);
      expect((await author.view(baton))['status'], 'collecting');
      expectPerformed(await author.confirmCancel('cancel', target));
      await recorder.flush(
        sendBarrier: (token) async {
          await db.query("SELECT pg_notify('entity_changes', @payload)", {
            'payload': jsonEncode({'entity': 'barrier', 'id': token}),
          });
        },
      );
      expect(
        recorder.messages,
        contains(
          allOf(
            containsPair('id', room.request),
            containsPair('entity', 'room_message'),
            containsPair('user_ids', contains(room.a.caller)),
          ),
        ),
      );
      final cancelled = await author.view(baton);
      expect(cancelled['status'], 'cancelled');
      expect(cancelled['taker'], isNull);
      expect(cancelled['coTaker'], isNull);
      await room.refuse(room.b, 'baton_respond', 'late-answer', {
        ...target,
        'can_help': true,
      });
      await room.refuse(author, 'baton_select', 'late-pick', {
        ...target,
        'user_id': room.a.caller,
      });
      await room.refuse(author, 'baton_update', 'late-edit', {
        ...target,
        'body': 'Different trip',
        'candidates': [candidate(room.a.caller, 3)],
      });
      expect(await author.view(baton), cancelled);
      await room.refuse(author, 'baton_cancel', 'late-cancel', target);
      expect(await author.view(baton), cancelled);
    },
  );
});
