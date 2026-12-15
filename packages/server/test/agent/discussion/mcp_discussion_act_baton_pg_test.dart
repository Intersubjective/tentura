@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/room_baton.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

Future<void>
main() => DiscussionPgFixture.register('discussion_baton_actions', (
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
