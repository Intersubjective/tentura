@Tags(['pg', 'repo-files', 'multi-connection'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_discussion_baton_fixture.dart';

Future<void> main() => BatonRoom.register('baton_together', (fixture) {
  late BatonRoom room;
  late DiscussionPgFixture partner;
  setUp(() async {
    room = fixture();
    partner = await room.member('Pat Lee');
  });

  JsonObject invitation(BatonIds baton, {bool accept = true}) => {
    'baton_id': baton.id,
    'inviter_user_id': room.a.caller,
    'accept': accept,
  };

  Future<void> block(String from, String to) => room.api.oauth.query(
    'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES (@a, @b, @a)',
    {'a': from, 'b': to},
  );

  Future<void> expectWaiting(BatonIds baton) async {
    final author = await room.author.view(baton);
    expect(
      author['candidates'],
      contains(answerRow(room.a.caller, 1, 'waiting')),
    );
    expect(author['eligibleCount'], 0);
    expect(author['pairs'] ?? [], isEmpty);
    for (final secret in [partner.caller, 'Pat Lee', 'declined']) {
      expect(jsonEncode(author), isNot(contains(secret)));
    }
  }

  for (final accept in [true, false]) {
    test(
      accept
          ? 'a pending partnership becomes one eligible pair only after consent'
          : 'a private decline returns the inviter to waiting',
      () async {
        final baton = await room.create();
        await room.a.answer(baton, partner: partner.caller);
        expect(await room.recipients(baton, 'batonPartnerAsked'), [
          partner.caller,
        ]);
        final pending = await partner.view(baton);
        expect(pending['viewerRole'], 'partner');
        expect(pending['partnerInvites'], [
          allOf(
            containsPair('fromUserId', room.a.caller),
            containsPair('status', 'pending'),
          ),
        ]);
        final inviter = await room.a.view(baton);
        expect(
          inviter['myPartner'],
          allOf(
            containsPair('id', partner.caller),
            containsPair('status', 'pending'),
          ),
        );
        await expectWaiting(baton);
        expectPerformed(
          await partner.act(
            'baton_partner_respond',
            'reply',
            invitation(baton, accept: accept),
          ),
        );
        final mine = await room.a.view(baton);
        expect(
          mine['myPartner'],
          containsPair('status', accept ? 'accepted' : 'declined'),
        );
        expect(mine['myResponse'], accept ? 'can_help' : 'waiting');
        final after = await partner.view(baton);
        if (accept) {
          expect(after['partnerInvites'], [
            allOf(
              containsPair('fromUserId', room.a.caller),
              containsPair('status', 'accepted'),
            ),
          ]);
          final author = await room.author.view(baton);
          expect(author['eligibleCount'], 1);
          expect(author['pairs'], [
            {'takerId': room.a.caller, 'partnerId': partner.caller, 'tier': 1},
          ]);
        } else {
          expect(after['partnerInvites'] ?? [], isEmpty);
          await expectWaiting(baton);
        }
      },
    );
  }

  for (final reason in [
    'self',
    'author',
    'outsider',
    'blocked by inviter',
    'blocked by partner',
    'fourth distinct partner',
    'negative response',
  ]) {
    test(
      'an ineligible proposal changes no answers or receipts: $reason',
      () async {
        final baton = await room.create();
        final target = switch (reason) {
          'self' => room.a.caller,
          'author' => room.author.caller,
          'outsider' => await room.people.createUser('Outside'),
          _ => partner.caller,
        };
        if (reason == 'blocked by inviter') await block(room.a.caller, target);
        if (reason == 'blocked by partner') await block(target, room.a.caller);
        if (reason == 'fourth distinct partner') {
          for (var i = 1; i <= 3; i++) {
            await room.a.answer(
              baton,
              partner: await room.admit('Helper $i'),
              operation: 'invite-$i',
            );
          }
          expect(
            await room.recipients(baton, 'batonPartnerAsked'),
            hasLength(3),
          );
        }
        await room.refuse(room.a, 'baton_respond', 'invalid-partner', {
          'baton_id': baton.id,
          'can_help': reason != 'negative response',
          'partner_user_id': target,
        });
      },
    );
  }

  for (final blocked in [true, false]) {
    test(
      blocked
          ? 'a new block invalidates an outstanding invitation'
          : 'an unnamed member cannot accept another person’s invitation',
      () async {
        final baton = await room.create();
        await room.a.answer(baton, partner: partner.caller);
        if (blocked) await block(room.a.caller, partner.caller);
        await room.refuse(
          blocked ? partner : room.b,
          'baton_partner_respond',
          'join',
          invitation(baton),
        );
        await expectWaiting(baton);
      },
    );
  }

  Future<void> expectTaken(
    BatonIds baton,
    String winner, {
    String? coTaker,
  }) async {
    final state = await room.author.view(baton);
    expect(state['status'], 'taken');
    expect(state['selectionMode'], 'manual');
    expect(state['taker'], containsPair('id', winner));
    expect(
      state['coTaker'],
      coTaker == null ? isNull : containsPair('id', coTaker),
    );
    final events = (await room.author.discussion())
        .map((item) => item['event'])
        .whereType<JsonObject>()
        .where(
          (event) =>
              event['semanticMarker'] == BeaconRoomSemanticMarker.batonTaken,
        );
    expect(events, hasLength(1));
    expect(
      events.single['payload'],
      allOf([
        containsPair('batonId', baton.id),
        containsPair('sourceMessageId', baton.message),
        containsPair('takerUserId', winner),
        if (coTaker != null) containsPair('coTakerUserId', coTaker),
      ]),
    );
    expect(
      await room.recipients(baton, 'batonTaken'),
      unorderedEquals([winner, ?coTaker]),
    );
  }

  for (final byPartner in [false, true]) {
    test(
      'naming the ${byPartner ? 'partner' : 'inviter'} selects the whole pair with one event and two receipts',
      () async {
        final baton = await room.create();
        await room.a.answer(baton, partner: partner.caller);
        expectPerformed(
          await partner.act(
            'baton_partner_respond',
            'accept',
            invitation(baton),
          ),
        );
        expectPerformed(
          await room.author.act('baton_select', 'choose-team', {
            'baton_id': baton.id,
            'user_id': byPartner ? partner.caller : room.a.caller,
          }),
        );
        await expectTaken(baton, room.a.caller, coTaker: partner.caller);
      },
    );
  }

  for (final state in [
    'waiting',
    'cannot help',
    'pending partner',
    'left',
    'no automatic choice',
    'empty user id',
  ]) {
    test('selection stays open for an unavailable choice: $state', () async {
      final baton = state == 'no automatic choice'
          ? await room.createInApp()
          : await room.create();
      if (state == 'cannot help') await room.a.answer(baton, willing: false);
      if (state == 'pending partner') {
        await room.a.answer(baton, partner: partner.caller);
      }
      if (state == 'left' || state == 'empty user id') {
        await room.a.answer(baton);
      }
      if (state == 'left') await room.leave(room.a);
      await room.refuse(room.author, 'baton_select', 'unavailable', {
        'baton_id': baton.id,
        if (state != 'no automatic choice')
          'user_id': state == 'empty user id' ? '' : room.a.caller,
      }, code: state == 'empty user id' ? invalidAction : unavailable);
      expect((await room.author.view(baton))['status'], 'collecting');
    });
  }

  for (final mixed in [false, true]) {
    test(
      'simultaneous ${mixed ? 'app and MCP' : 'MCP'} selections and winner retry leave one taker, event and receipt',
      () async {
        final baton = await room.create();
        await room.a.answer(baton);
        await room.b.answer(baton);
        final author = room.author;
        final first = room.a.caller;
        final second = room.b.caller;
        Future<JsonObject?> choose(String user) async {
          if (mixed && user == second) {
            try {
              await getIt<RoomBatonCase>().select(
                actorId: author.caller,
                batonId: baton.id,
                userId: user,
              );
            } on BatonNotCollectingException {
              return null;
            }
            return author.view(baton);
          }
          final response = await author.act(
            'baton_select',
            user == first ? 'pick-a' : 'pick-b',
            {
              'baton_id': baton.id,
              'user_id': user,
            },
          );
          if (requireResult(response)['isError'] == true) {
            expectMcpRefusal(response, unavailable);
            return null;
          }
          return expectPerformed(response);
        }

        final results = await Future.wait([choose(first), choose(second)]);
        final applied = results.nonNulls.single;
        final winner = results.first != null ? first : second;
        await expectTaken(baton, winner);
        final before = await room.effects();
        final retry = await choose(winner);
        // Only MCP carries an operation_id and returns a cached result. The
        // app repeats a plain select, which must refuse the now-closed Baton.
        if (mixed && winner == second) {
          expect(
            retry,
            isNull,
            reason: 'app retry must see BatonNotCollecting',
          );
        } else {
          expect(retry, applied);
        }
        expect(await room.effects(), before);
        await expectTaken(baton, winner);
      },
    );
  }
}, connections: 4);
