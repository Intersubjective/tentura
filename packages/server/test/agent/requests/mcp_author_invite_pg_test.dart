@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/utils/id.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_delegated_coordination_fixture.dart';
import 'mcp_participants_fixture.dart';

typedef _Action = DelegatedAction;

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await registerGrantTests('author_invites', (fixture) {
    late DelegatedRequest r;
    setUp(() async {
      r = await DelegatedRequest.seed(fixture());
    });

    Future<void> checkState(String invite, String status) async {
      expect(await r.appInvites(), [
        allOf(
          containsPair('inviteId', invite),
          containsPair('status', status),
          containsPair('note', inviteNote),
          containsPair('inviteeId', r.member.id),
        ),
      ]);
      expect(await r.pending(), [
        if (status == 'pending')
          allOf(
            containsPair('inviteId', invite),
            containsPair('note', inviteNote),
            containsPair('beaconId', r.id),
            containsPair('inviterId', r.author.id),
            containsPair('sourcePostId', r.post),
            containsPair('beaconTitle', childTitle),
          ),
      ]);
      final members = await r.rows('beacon_participant');
      expect(
        members.any(
          (row) =>
              row['user_id'] == r.member.id &&
              row['room_access'] == RoomAccessBits.admitted,
        ),
        status == 'accepted',
      );
    }

    test(
      'an earlier Post member gets one pending invitation and one forward',
      () async {
        final created = await r.author.apply(_Action.create, r.invitation);
        expect(created['outcome'], 'invited');
        expect(created['invite_id'], isNotEmpty);
        await checkState(created['invite_id']! as String, 'pending');
        expect(await r.rows('beacon_forward_edge'), [
          containsPair('recipient_id', r.member.id),
        ]);
        final before = await r.effects();
        for (final (user, outcome) in [
          (r.member.id, 'alreadyInvited'),
          (await r.people.createUser('Non-member'), 'notEligible'),
        ]) {
          final retry = await r.author.apply(_Action.create, r.target(user));
          expect(retry['outcome'], outcome);
          expect(await r.effects(), before);
        }
      },
    );

    for (final outcome in ['recipientPaused', 'blocked']) {
      test(
        'an eligible but unavailable member returns $outcome without delivery',
        () async {
          if (outcome == 'blocked') {
            await r.block(r.member.id, r.author.id);
          } else {
            await fixture().oauth.query(
              'INSERT INTO public.user_availability (user_id,resume_on) VALUES (@user,public.utc_today()+3)',
              {'user': r.member.id},
            );
          }
          final before = await r.effects();
          expect(
            (await r.author.apply(
              _Action.create,
              r.target(r.member.id),
            ))['outcome'],
            outcome,
          );
          expect(await r.effects(), before);
        },
      );
    }

    test('only the author of a Request grown from a Post can invite', () async {
      final reader = await r.viewer(
        await r.people.createUser('Forwarded reader'),
      );
      await r.forward(reader.id);
      await r.expectNotAuthor(reader, _Action.create, r.member.id);
      final ordinary = await r.people.createRequest(
        r.author.id,
        'Not from a Post',
      );
      final invites = await r.author.rows('beacon_author_invite');
      final edges = await r.author.rows('beacon_forward_edge');
      for (final id in [ordinary, generateId('B')]) {
        expectMcpRefusal(
          await r.author.attempt(_Action.create, {
            ...r.invitation,
            'request_id': id,
          }),
          'request_unavailable',
        );
        expect(await r.author.rows('beacon_author_invite'), invites);
        expect(await r.author.rows('beacon_forward_edge'), edges);
      }
    });

    test(
      'personal pending invitations and author history follow the app for each reader',
      () async {
        final invite = await r.invite();
        final other = await r.viewer(await r.people.createUser('Reader'));
        await r.forward(other.id);
        final steward = await r.viewer(await r.people.createUser('Steward'));
        await r.volunteer(steward.id, admit: true);
        await r.appManage(_Action.promote, steward.id);
        // A second person's pending invitation must not appear in the first
        // person's list, even after the first person declines.
        final second = await DelegatedRequest.bud(r.author, other);
        final otherInvite = await second.invite();
        final hostInvite = await r.appInviteAction(
          _Action.create,
          recipient: r.host,
        );
        expect(hostInvite['outcome'], 'invited');
        for (final declined in [false, true]) {
          if (declined) {
            await r.appInviteAction(_Action.decline, invite: invite);
          }
          for (final reader in [r.author, r.member, steward, other]) {
            final personal = await r.pending(reader);
            expect(personal.map((row) => row['inviteId']), [
              if (reader == r.member && !declined) invite,
              if (reader == other) otherInvite,
            ]);
            // The app resolver filters history by author, returning [] for
            // non-authors even when they can see the Request.
            final history = await r.appInvites(reader);
            expect(
              history.map((row) => row['status']),
              unorderedEquals([
                if (reader == r.author) ...[
                  'pending',
                  if (declined) 'declined' else 'pending',
                ],
              ]),
            );
            _expectInvites(await reader.read(_Action.mine.tool), personal);
            _expectInvites(
              await reader.read(_Action.invites.tool, r.request),
              history,
            );
          }
        }
      },
    );

    test(
      'Request invitation history does not disclose a hidden Request',
      () async {
        await r.invite();
        await r.expectHidden(_Action.invites);
      },
    );

    Future<void> transition(
      _Action action,
      String invite,
      String status,
    ) async {
      final actor = action.byInvitee ? r.member : r.author;
      final args = {'invite_id': invite};
      expect((await actor.apply(action, args))['status'], status);
      await checkState(invite, status);
      final before = await r.effects();
      expect((await actor.apply(action, args))['status'], status);
      await checkState(invite, status);
      expect(
        await r.effects(),
        before,
        reason:
            'Retry with a fresh operation must not repeat commitments, forwards or notifications',
      );
    }

    test('accept admits once on the author’s MCP roster', () async {
      final invite = await r.invite();
      await transition(_Action.accept, invite, 'accepted');
      expect(await r.rows('beacon_commitment_event'), isNotEmpty);
      final roster = participantRows(
        readToolOutput(
          await participantRead(r.author, ParticipantAction.roster, r.id),
        ),
        ParticipantAction.roster,
      );
      expect(
        roster
            .map((row) => field(row, 'userId'))
            .where((id) => id == r.member.id),
        hasLength(1),
      );
    });

    test(
      'accept admits once on both the Hasura roster and the author’s MCP roster',
      () async {
        final invite = await r.invite();
        await transition(_Action.accept, invite, 'accepted');
        expect(await r.rows('beacon_commitment_event'), isNotEmpty);
        final graph = await startKnowledgeHasura(fixture());
        expectMembership(
          await readMembership(graph, r.author, r.id, r.member.id),
          r.member.id,
          admitted: true,
        );
      },
      skip: noHasura,
    );

    test(
      'decline and undo restore an acceptable invite without admitting early',
      () async {
        final invite = await r.invite();
        await transition(_Action.decline, invite, 'declined');
        await transition(_Action.revert, invite, 'pending');
        await transition(_Action.accept, invite, 'accepted');
      },
    );

    test(
      'withdraw removes the pending invite and cancels its unread forward once',
      () async {
        final invite = await r.invite();
        final edge = (await r.rows('beacon_forward_edge')).single;
        expect(edge['recipient_read_at'], isNull);
        expect(edge['cancelled_at'], isNull);
        await transition(_Action.withdraw, invite, 'withdrawn');
        final after = (await r.rows('beacon_forward_edge')).single;
        expect(after['id'], edge['id']);
        expect(after['cancelled_at'], isNotNull);
      },
    );

    test(
      'withdraw preserves the ordinary forward after the invitee opens it',
      () async {
        final invite = await r.invite();
        await fixture().expectMutationSuccess(
          r.member.jwt,
          'mutation { beaconForwardMarkRead(id: "${r.id}") }',
          'beaconForwardMarkRead',
        );
        final edge = (await r.rows('beacon_forward_edge')).single;
        expect(edge['recipient_read_at'], isNotNull);
        expect(edge['cancelled_at'], isNull);
        await transition(_Action.withdraw, invite, 'withdrawn');
        final after = (await r.rows('beacon_forward_edge')).single;
        expect(after['id'], edge['id']);
        expect(after['recipient_read_at'], edge['recipient_read_at']);
        expect(after['cancelled_at'], isNull);
      },
    );

    for (final (state, setup, refused) in [
      ('accepted', _Action.accept, _Action.withdraw),
      ('accepted', _Action.accept, _Action.revert),
      ('withdrawn', _Action.withdraw, _Action.revert),
      ('withdrawn', _Action.withdraw, _Action.accept),
    ]) {
      test(
        '${refused.tool} cannot change an $state invitation or room membership',
        () async {
          final invite = await r.invite();
          await r.appInviteAction(setup, invite: invite);
          final before = await r.effects();
          final actor = refused.byInvitee ? r.member : r.author;
          expectMcpRefusal(
            await actor.decide(refused, {'invite_id': invite}),
            'invite_not_pending',
          );
          expect(await r.effects(), before);
          await checkState(invite, state);
        },
      );
    }

    for (final action in [
      _Action.accept,
      _Action.decline,
      _Action.revert,
      _Action.withdraw,
    ]) {
      test(
        '${action.tool} masks another person’s invitation exactly like an unknown ID',
        () async {
          final invite = await r.invite();
          if (action == _Action.revert) {
            await r.appInviteAction(_Action.decline, invite: invite);
          }
          for (final actor in [
            if (action.byInvitee) r.author else r.member,
            await r.viewer(await r.people.createUser('Outsider')),
          ]) {
            await actor.policy(confirm: AgentConfirmMode.none);
            final before = await r.effects();
            final actual = await actor.attempt(action, {
              'invite_id': invite,
            });
            expectMcpRefusal(actual, 'invite_unavailable');
            final missing = await actor.attempt(action, {
              'invite_id': generateId('BI'),
            });
            expect(actual.bodyBytes, missing.bodyBytes);
            expect(await r.effects(), before);
          }
          await checkState(
            invite,
            action == _Action.revert ? 'declined' : 'pending',
          );
        },
      );
    }
  });
}

void _expectInvites(JsonObject result, List<JsonObject> app) {
  final items = jsonRows(result['items'] ?? result['invites']);
  expect(
    items.map((row) => field(row, 'inviteId')),
    unorderedEquals(app.map((row) => row['inviteId'])),
  );
  for (final expected in app) {
    final row = items.singleWhere(
      (item) => field(item, 'inviteId') == expected['inviteId'],
    );
    for (final entry in expected.entries) {
      final name = entry.key.replaceFirst('beacon', 'request');
      final value = field(row, name) ?? field(row, entry.key);
      if (name == 'createdAt') {
        expect(
          DateTime.parse(value! as String),
          DateTime.parse(entry.value! as String),
        );
      } else {
        expect(value, entry.value, reason: name);
      }
    }
  }
}
