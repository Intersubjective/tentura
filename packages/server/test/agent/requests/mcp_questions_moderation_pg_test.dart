@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../discussion/mcp_discussion_pg_fixture.dart'
    show discussionPost, expectWriteDenied, postedId;
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_delegated_coordination_fixture.dart';

Future<void> main() => registerGrantTests('questions_moderation', (fixture) {
  const ban = DelegatedAction.ban;
  const unban = DelegatedAction.unban;
  late DelegatedRequest r;
  late JsonObject target;
  setUp(() async {
    r = await DelegatedRequest.seed(fixture());
    target = r.target(r.member.id);
    await r.forward(r.member.id);
  });

  Future<void> offer() => getIt<HelpOfferCase>().offerHelp(
    beaconId: r.id,
    userId: r.member.id,
    message: 'I can help',
  );
  Future<void> withdraw() => getIt<HelpOfferCase>().withdraw(
    beaconId: r.id,
    userId: r.member.id,
    withdrawReason: 'timing',
  );

  for (final (level, reason) in [(2, null), (1, 'withdrew'), (0, 'removed')]) {
    test(
      'level $level matches Questions policy and the app without opening or marking anything seen',
      () async {
        if (level == 1) {
          await offer();
          await withdraw();
        }
        if (level == 0) await r.appManage(ban, r.member.id);
        final scopes = await r.rows('coordination_item');
        final seen = await r.rows('beacon_room_seen');
        await expectStanding(r, level, reason);
        expect(await r.rows('coordination_item'), scopes);
        expect(await r.rows('beacon_room_seen'), seen);
      },
    );
  }

  test('Questions standing does not disclose a hidden Request', () async {
    await r.expectHidden(DelegatedAction.access);
  });

  test(
    'removal blocks reading and posting; undo restores the forwarded recipient without changing admission',
    () async {
      final args = {...r.request, 'scope': 'questions'};
      final question = postedId(
        await r.member.call(discussionPost, {
          ...args,
          'body': 'Which entrance?',
          'operation_id': 'ask',
        }),
      );
      final members = await r.rows('beacon_participant');
      final messages = await r.rows('beacon_room_message');
      for (var i = 0; i < 2; i++) {
        await r.author.apply(ban, target);
        await expectStanding(r, 0, 'removed');
        expect(await r.rows('beacon_lobby_ban'), [
          containsPair('user_id', r.member.id),
        ]);
        expect(await r.rows('beacon_participant'), members);
      }
      final denied = await r.member.call('tentura_discussion_read', args);
      // The legacy read masks inaccessible discussions as missing. Also
      // accept the documented tool-level refusal, never an empty success.
      if (jsonDecode(denied.body) case {
        'error': {'message': 'Invalid params'},
      }) {
        final missing = await r.member.call('tentura_discussion_read', {
          ...args,
          'request_id': generateId('B'),
        });
        expect(denied.statusCode, 200);
        expect(denied.bodyBytes, missing.bodyBytes);
      } else {
        expectMcpRefusal(denied, 'discussion_unavailable');
      }
      expect(denied.body, isNot(contains(question)));
      expect(denied.body, isNot(contains('Which entrance?')));
      expectWriteDenied(
        await r.member.call(discussionPost, {
          ...args,
          'body': 'Can I still post?',
          'operation_id': 'denied',
        }),
      );
      expect(await r.rows('beacon_room_message'), messages);
      for (var i = 0; i < 2; i++) {
        await r.author.apply(unban, target);
        await expectStanding(r, 2, null);
        expect(await r.rows('beacon_lobby_ban'), isEmpty);
        expect(await r.rows('beacon_participant'), members);
      }
      expect(
        (await r.member.read('tentura_discussion_read', args))['items'],
        contains(containsPair('id', question)),
      );
      postedId(
        await r.member.call(discussionPost, {
          ...args,
          'body': 'Back again',
          'operation_id': 'restored',
        }),
      );
    },
  );

  test(
    'a renewed offer does not override removal and undo after withdrawal restores only reading',
    () async {
      await offer();
      await withdraw();
      await r.author.apply(ban, target);
      await offer();
      await expectStanding(r, 0, 'removed');
      await withdraw();
      final members = await r.rows('beacon_participant');
      await r.author.apply(unban, target);
      await expectStanding(r, 1, 'withdrew');
      expect(await r.rows('beacon_participant'), members);
    },
  );

  test('the author cannot remove themselves from Questions', () async {
    final before = await r.effects();
    final reply = await r.author.decide(ban, r.target(r.author.id));
    expect(
      refusal(expectDocumentedCode(reply))['code'],
      isIn(['request_unavailable', 'invalid_request', 'invalid_target']),
    );
    expect(await r.effects(), before);
  });

  for (final role in ['steward', 'helper', 'outsider']) {
    test('a $role cannot remove or restore a Questions reader', () async {
      final caller = await r.viewer(await r.people.createUser(role));
      if (role != 'outsider') await r.volunteer(caller.id, admit: true);
      if (role == 'steward') {
        await r.appManage(DelegatedAction.promote, caller.id);
      }
      await r.expectNotAuthor(caller, ban, r.member.id);
      await r.appManage(ban, r.member.id);
      await r.expectNotAuthor(caller, unban, r.member.id);
    });
  }
});
