@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_discussion_baton_fixture.dart';

Future<void> main() => BatonRoom.register('baton_access', (fixture) {
  late BatonRoom room;
  setUp(() {
    room = fixture();
  });

  Future<void> checkAuthorActions(
    DiscussionPgFixture actor,
    BatonIds baton,
  ) async {
    final target = {'baton_id': baton.id};
    await room.refuse(actor, 'baton_update', 'edit', {
      ...target,
      'body': 'Another trip',
      'candidates': [candidate(room.a.caller, 3)],
    });
    await room.refuse(actor, 'baton_cancel', 'cancel', target);
    await room.refuse(actor, 'baton_select', 'choose', {
      ...target,
      'user_id': room.a.caller,
    });
  }

  for (final role in ['author', 'candidate', 'partner']) {
    test(
      'a former $role loses write access and both Discussion and Plan visibility',
      () async {
        final baton = role == 'author'
            ? await room.createInApp()
            : await room.create();
        final actor = switch (role) {
          'author' => room.author,
          'candidate' => room.a,
          _ => await room.member('Pat Lee'),
        };
        if (role == 'author') await room.a.answer(baton);
        if (role == 'partner') {
          await room.a.answer(baton, partner: actor.caller);
        }
        expect((await actor.view(baton))['viewerRole'], role);
        final plan = readToolOutput(await actor.readRoom(plan: true));
        expect(
          (plan['links']! as JsonObject)['items'],
          contains(containsPair('messageId', baton.message)),
        );
        await room.leave(actor);
        switch (role) {
          case 'author':
            await room.refuse(
              actor,
              'baton_create',
              'another-trip',
              room.proposal,
            );
            await checkAuthorActions(actor, baton);
          case 'candidate':
            await room.refuse(actor, 'baton_respond', 'offer', {
              'baton_id': baton.id,
              'can_help': true,
            });
          case 'partner':
            await room.refuse(actor, 'baton_partner_respond', 'join', {
              'baton_id': baton.id,
              'inviter_user_id': room.a.caller,
              'accept': true,
            });
        }
        final history = await actor.readRoom();
        final links = await actor.readRoom(plan: true);
        expectMcpError(history, -32602);
        expectMcpRefusal(links, 'request_unavailable');
        for (final response in [history, links]) {
          for (final secret in [baton.id, baton.message, ask]) {
            expect(response.body, isNot(contains(secret)));
          }
        }
        // Declining even after departure releases the inviter, without
        // re-opening any read access or allowing acceptance.
        if (role == 'partner') {
          expectPerformed(
            await actor.act('baton_partner_respond', 'decline', {
              'baton_id': baton.id,
              'inviter_user_id': room.a.caller,
              'accept': false,
            }),
          );
          expect(
            (await room.a.view(baton))['myPartner'],
            containsPair('status', 'declined'),
          );
        }
      },
    );
  }

  for (final outsider in [true, false]) {
    test(
      '${outsider ? 'an outsider' : 'an admitted non-author'} cannot manage someone else’s ask',
      () async {
        final actor = await room.member('Another person', admit: !outsider);
        final baton = await room.createInApp();
        await room.a.answer(baton);
        if (outsider) {
          await room.refuse(actor, 'baton_create', 'post', room.proposal);
        }
        await checkAuthorActions(actor, baton);
        await room.refuse(actor, 'baton_respond', 'answer', {
          'baton_id': baton.id,
          'can_help': true,
        });
        await room.refuse(actor, 'baton_partner_respond', 'join', {
          'baton_id': baton.id,
          'inviter_user_id': room.a.caller,
          'accept': true,
        });
      },
    );
  }

  test(
    'membership in both Requests does not permit substituting their Baton IDs',
    () async {
      final partner = await room.member('Pat Lee');
      final baton = await room.createInApp();
      await room.a.answer(baton);
      await room.b.answer(baton, partner: partner.caller);
      final other = await room.people.createRequest(
        room.organizer,
        'Another move',
      );
      Future<DiscussionPgFixture> elsewhere(DiscussionPgFixture actor) async {
        final viewer = DiscussionPgFixture(actor.data, room.organizer, other);
        await viewer.admitCaller();
        return viewer;
      }

      final author = await elsewhere(room.author);
      final candidate = await elsewhere(room.a);
      await elsewhere(room.b);
      final invited = await elsewhere(partner);
      await checkAuthorActions(author, baton);
      await room.refuse(candidate, 'baton_respond', 'withdraw', {
        'baton_id': baton.id,
        'can_help': false,
      });
      await room.refuse(invited, 'baton_partner_respond', 'accept', {
        'baton_id': baton.id,
        'inviter_user_id': room.b.caller,
        'accept': true,
      });
    },
  );

  test(
    'every Baton action challenges an otherwise eligible read-only caller for discussions.write',
    () async {
      final reader = await room.member('Reader', readOnly: true);
      final baton = await room.create();
      expect((await reader.view(baton))['viewerRole'], 'observer');
      await room.a.answer(baton);
      await room.b.answer(baton, partner: reader.caller);
      final author = await room.signIn(room.author.caller, readOnly: true);
      final candidate = await room.signIn(room.a.caller, readOnly: true);
      expect((await author.view(baton))['viewerRole'], 'author');
      expect((await candidate.view(baton))['viewerRole'], 'candidate');
      expect((await reader.view(baton))['viewerRole'], 'partner');

      final before = await room.effects();
      final target = {'baton_id': baton.id};
      for (final (actor, action, fields) in [
        (reader, 'baton_create', room.proposal),
        (
          author,
          'baton_update',
          {...target, ...room.proposal, 'body': 'Another trip'},
        ),
        (author, 'baton_cancel', target),
        (author, 'baton_select', {...target, 'user_id': room.a.caller}),
        (candidate, 'baton_respond', {...target, 'can_help': false}),
        (
          reader,
          'baton_partner_respond',
          {
            ...target,
            'inviter_user_id': room.b.caller,
            'accept': true,
          },
        ),
      ]) {
        expectMcpScopeDenial(
          await actor.act(action, 'read-only-$action', fields),
          'discussions.write',
        );
        expect(await room.effects(), before, reason: action);
      }
    },
  );
});
