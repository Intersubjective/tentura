@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/room_baton.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_baton_fixture.dart'
    show BatonRoom, BatonViewer, answerRow, expectPerformed;
import 'mcp_discussion_pg_fixture.dart';

Future<void> main() async {
  await _existingActions();
  await _registerBatonViews();
}

Future<void>
_existingActions() => DiscussionPgFixture.register('discussion_baton_actions', (
  fixture,
) {
  late DiscussionPgFixture room;
  late RoomBatonCase app;
  late String member;

  setUp(() async {
    room = fixture();
    app = getIt<RoomBatonCase>();
    member = await PeopleReadPgFixture(room.mcp).createUser('Jo Patel');
    await room.admitMember(member);
  });

  Future<String> createBaton({
    required String author,
    required String candidate,
  }) async {
    final baton = await app.create(
      actorId: author,
      beaconId: room.request,
      text: 'Who can drive?',
      candidates: [(userId: candidate, tier: 1)],
    );
    return baton.id;
  }

  Future<List<JsonObject>> candidates(String baton) async {
    final rows = await room.mcp.oauth.query(
      'SELECT * FROM public.beacon_room_baton_candidate WHERE baton_id = @id ORDER BY user_id',
      {'id': baton},
    );
    return [for (final row in rows) row.toColumnMap()];
  }

  Future<JsonObject> selection(String baton) async {
    final rows = await room.mcp.oauth.query(
      'SELECT status, taker_id, selection_mode, resolved_at FROM public.beacon_room_baton WHERE id = @id',
      {'id': baton},
    );
    return rows.single.toColumnMap();
  }

  test('a candidate can record that they can help', () async {
    final baton = await createBaton(
      author: room.organizer,
      candidate: room.caller,
    );
    expect(
      (await candidates(baton)).single['response'],
      BatonResponse.waiting.smallintValue,
    );
    expectApplied(
      await room.act('baton_respond', 'can-drive', {
        'baton_id': baton,
        'can_help': true,
      }),
    );
    expect(await candidates(baton), [
      allOf(
        containsPair('user_id', room.caller),
        containsPair('response', BatonResponse.canHelp.smallintValue),
        containsPair('responded_at', isA<DateTime>()),
      ),
    ]);
  });

  test('an admitted non-candidate cannot respond to a baton', () async {
    final baton = await createBaton(author: room.organizer, candidate: member);
    final before = await candidates(baton);
    expect(before.single['user_id'], member);
    expectActDenied(
      await room.act('baton_respond', 'unsolicited-answer', {
        'baton_id': baton,
        'can_help': true,
      }),
    );
    expect(await candidates(baton), before);
  });

  test('the named partner can accept a candidate’s invitation', () async {
    final baton = await createBaton(author: room.organizer, candidate: member);
    await app.respond(
      actorId: member,
      batonId: baton,
      canHelp: true,
      partnerUserId: room.caller,
    );
    expect(
      (await candidates(baton)).single,
      allOf(
        containsPair('partner_user_id', room.caller),
        containsPair(
          'partner_response',
          BatonPartnerResponse.pending.smallintValue,
        ),
      ),
    );

    expectApplied(
      await room.act('baton_partner_respond', 'join-driving-pair', {
        'baton_id': baton,
        'inviter_user_id': member,
        'accept': true,
      }),
    );
    expect(await candidates(baton), [
      allOf(
        containsPair('user_id', member),
        containsPair('partner_user_id', room.caller),
        containsPair(
          'partner_response',
          BatonPartnerResponse.accepted.smallintValue,
        ),
        containsPair('partner_responded_at', isA<DateTime>()),
      ),
    ]);
  });

  test(
    'an admitted caller cannot accept an invitation meant for someone else',
    () async {
      final baton = await createBaton(
        author: room.organizer,
        candidate: member,
      );
      final other = await PeopleReadPgFixture(
        room.mcp,
      ).createUser('Sam Rivera');
      await room.admitMember(other);
      await app.respond(
        actorId: member,
        batonId: baton,
        canHelp: true,
        partnerUserId: other,
      );
      final before = await candidates(baton);
      expect(before.single['partner_user_id'], other);

      expectActDenied(
        await room.act(
          'baton_partner_respond',
          'accept-someone-elses-invitation',
          {
            'baton_id': baton,
            'inviter_user_id': member,
            'accept': true,
          },
        ),
      );
      expect(await candidates(baton), before);
    },
  );

  test('the author can select a willing candidate as the taker', () async {
    final baton = await createBaton(author: room.caller, candidate: member);
    await app.respond(actorId: member, batonId: baton, canHelp: true);
    expect(
      (await selection(baton))['status'],
      BatonStatus.collecting.smallintValue,
    );

    expectApplied(
      await room.act('baton_select', 'choose-driver', {
        'baton_id': baton,
        'user_id': member,
      }),
    );
    expect(
      await selection(baton),
      allOf(
        containsPair('status', BatonStatus.taken.smallintValue),
        containsPair('taker_id', member),
        containsPair('selection_mode', BatonSelectionMode.manual.smallintValue),
        containsPair('resolved_at', isA<DateTime>()),
      ),
    );
  });

  test('an admitted non-author cannot select a taker', () async {
    final baton = await createBaton(author: room.organizer, candidate: member);
    await app.respond(actorId: member, batonId: baton, canHelp: true);
    final before = await selection(baton);
    expect(before['status'], BatonStatus.collecting.smallintValue);
    expect(before['taker_id'], isNull);

    expectActDenied(
      await room.act('baton_select', 'unauthorized-selection', {
        'baton_id': baton,
        'user_id': member,
      }),
    );
    expect(await selection(baton), before);
  });
});

Future<void> _registerBatonViews() => BatonRoom.register('baton_views', (
  fixture,
) {
  test(
    'changing a response updates the author view but never reveals the roster to other members',
    () async {
      final room = fixture();
      final observer = await room.member('Observer');
      final baton = await room.create();
      await room.b.answer(baton);
      for (final (willing, answer) in [
        (true, 'can_help'),
        (false, 'cant_help'),
      ]) {
        await room.a.answer(baton, willing: willing, operation: answer);
        final stored = await room.api.oauth.query(
          'SELECT response FROM public.beacon_room_baton_candidate WHERE baton_id = @id AND user_id = @user',
          {'id': baton.id, 'user': room.a.caller},
        );
        expect(
          stored.single.single,
          (willing ? BatonResponse.canHelp : BatonResponse.cantHelp)
              .smallintValue,
        );
        final author = await room.author.view(baton);
        expect(author['viewerRole'], 'author');
        expect(author['allAnswered'], isTrue);
        expect(author['eligibleCount'], willing ? 2 : 1);
        expect(
          author['candidates'],
          unorderedEquals([
            answerRow(room.a.caller, 1, answer),
            answerRow(room.b.caller, 2, 'can_help'),
          ]),
        );
        final common = {'id': baton.id, 'status': 'collecting'};
        expect(await room.a.view(baton), {
          ...common,
          'viewerRole': 'candidate',
          'myResponse': answer,
        });
        expect(await room.b.view(baton), {
          ...common,
          'viewerRole': 'candidate',
          'myResponse': 'can_help',
        });
        expect(await observer.view(baton), {
          ...common,
          'viewerRole': 'observer',
        });
      }
    },
  );

  for (final auto in [true, false]) {
    test(
      auto
          ? 'automatic selection prefers the available first tier'
          : 'manual selection honors a willing lower-priority candidate',
      () async {
        final room = fixture();
        final baton = auto ? await room.createInApp() : await room.create();
        await room.b.answer(baton);
        await room.a.answer(baton);
        expectPerformed(
          await room.author.act('baton_select', 'select', {
            'baton_id': baton.id,
            if (!auto) 'user_id': room.b.caller,
          }),
        );
        final view = await room.author.view(baton);
        expect(view['status'], 'taken');
        expect(view['selectionMode'], auto ? 'auto' : 'manual');
        expect(
          view['taker'],
          containsPair('id', auto ? room.a.caller : room.b.caller),
        );
        expect(view['coTaker'], isNull);
      },
    );
  }
});
