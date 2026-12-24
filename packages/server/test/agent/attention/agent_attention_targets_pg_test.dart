@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../requests/mcp_activity_fixture.dart';
import '../requests/mcp_participants_fixture.dart'
    show ParticipantAction, readRows;
import 'agent_attention_pg_fixture.dart'
    show AttentionFixture, mentionText, singleChange;

JsonObject _event(
  JsonObject page,
  String kind,
  JsonObject? target, {
  bool live = false,
}) {
  final changes = jsonRows(page['changes']);
  final outstanding = jsonRows(page['outstanding']);
  final row = changes.singleWhere((r) => r['kind'] == kind);
  for (final event in [...changes, ...outstanding]) {
    expect(event, contains('target'));
    expect(event['obligation'], isA<bool>());
    expect(event['created_at'], isA<String>());
    expect(event['surface'], isA<String>());
  }
  expect(row, containsPair('target', target));
  expect(row['obligation'], live);
  expect(outstanding.where((r) => r['kind'] == kind), [if (live) row]);
  return row;
}

({String request, String id}) _link(JsonObject event) {
  final target = event['target']! as JsonObject;
  return (request: target['requestId']! as String, id: target['id']! as String);
}

Future<void> main() => registerGrantTests('activity_targets', (fixture) {
  test(
    'a pending offer opens the helper and stops requiring action on admission',
    () async {
      final offer = await AdmissionOffer.create(fixture(), foreign: true);
      final author = await reader(fixture(), offer.author);
      final target = destination(offer.id, 'participant', offer.helper);
      await ageEvents(fixture(), offer.id);
      final pending = _event(
        await author.read(attentionTool),
        'helpOfferSubmitted',
        target,
        live: true,
      );
      expect(pending['requestId'], offer.id);
      expect(pending['userId'], offer.helper);
      expect(
        await readRows(
          author,
          ParticipantAction.offers,
          _link(pending).request,
        ),
        contains(containsPair('userId', _link(pending).id)),
      );
      final before = await author.read(overviewTool);
      expect(before['openObligationsCount'], 1);
      expect(before['profile'], containsPair('id', offer.author));
      await accept(offer);
      await ageEvents(fixture(), offer.id);
      final after = await author.read(attentionTool);
      expect(jsonRows(after['outstanding']), isEmpty);
      for (final row in jsonRows(
        after['changes'],
      ).where((r) => r['id'] == pending['id'])) {
        expect(row['obligation'], false);
      }
      final joined = _event(after, 'participantJoined', target);
      expect(joined['surface'], 'myWork');
      expect(joined['userId'], offer.helper);
      expect(
        await readRows(author, ParticipantAction.roster, _link(joined).request),
        contains(containsPair('userId', _link(joined).id)),
      );
      expect((await author.read(overviewTool))['openObligationsCount'], 0);
    },
  );

  test(
    'a due step, pending Plan and the next turn open the assigned steps',
    () async {
      final room = await PlanRoom.create(fixture());
      final helper = await room.viewer(room.helper);
      await ageEvents(room.api, room.id);
      final page = await helper.read(attentionTool);
      final due = _link(
        _event(
          page,
          'planStepDue',
          destination(room.id, 'planStep', room.a.id),
          live: true,
        ),
      );
      final change = _link(
        _event(
          page,
          'planChangePending',
          destination(room.id, 'plan', room.id),
          live: true,
        ),
      );
      expect((await helper.plan(change.id))['revisionSeq'], 1);
      expect(
        jsonRows((await helper.plan(due.request, step: due.id))['steps']),
        contains(containsPair('id', room.a.id)),
      );
      await room.tick();
      await ageEvents(room.api, room.id);
      final next = await room.viewer(room.member);
      final turn = _link(
        _event(
          await next.read(attentionTool),
          'planStepTurn',
          destination(room.id, 'planStep', room.b.id),
          live: true,
        ),
      );
      expect(
        jsonRows((await next.plan(turn.request, step: turn.id))['steps']),
        contains(containsPair('id', room.b.id)),
      );
    },
  );

  test(
    'ambient Plan edits and Request status changes are information, not assignments',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 0);
      final observer = await room.offer.volunteer('Observer', admit: true);
      await room.save(1);
      await room.offer.setStatus(BeaconStatus.enoughHelp);
      await ageEvents(room.api, room.id);
      final member = await room.viewer(observer);
      final page = await member.read(attentionTool);
      final edit = _link(
        _event(page, 'planEdited', destination(room.id, 'plan', room.id)),
      );
      final status = _link(
        _event(
          page,
          'requestStatusChanged',
          destination(room.id, 'request', room.id),
        ),
      );
      expect(
        (await member.read('tentura_request_get', {
          'request_id': status.id,
        }))['id'],
        room.id,
      );
      expect((await member.plan(edit.id))['revisionSeq'], 1);
    },
  );

  test('the Post author can follow a first response to the Post', () async {
    final post = await FactRoom.create(fixture(), post: true);
    final responder = await post.invite();
    await getIt<BeaconRoomCase>().createMessage(
      beaconId: post.id,
      userId: responder,
      body: 'I can bring the chairs',
    );
    await ageEvents(post.api, post.id);
    final host = await reader(post.api, post.author);
    final response = _link(
      _event(
        await host.read(attentionTool),
        'postFirstResponse',
        destination(post.id, 'post', post.id),
      ),
    );
    final opened = await host.read('tentura_post_get', {
      'post_id': response.id,
    });
    expect(opened['post_id'], post.id);
  });

  test(
    'a read-only grant sees a mention but cannot navigate to the Discussion message',
    () async {
      final f = await AttentionFixture.create(fixture());
      await f.offer();
      await f.admit();
      final receipt = await f.mention();
      await ageEvents(f.api, f.request);
      final page = await f.page();
      final mention = singleChange(page, 'roomMention');
      expect(mention['id'], receipt);
      expect(jsonEncode(page), isNot(contains(mentionText)));
      expect(mention, containsPair('target', null));
    },
  );

  for (final discussion in [true, false]) {
    test(
      'a Baton invitation is informational and ${discussion ? 'opens its message' : 'has no destination without discussions.read'}',
      () async {
        final room = await PlanRoom.create(fixture(), revisions: 0);
        final baton = await getIt<RoomBatonCase>().create(
          actorId: room.author,
          beaconId: room.id,
          text: 'Can you help?',
          candidates: [(userId: room.helper, tier: 1)],
        );
        await ageEvents(room.api, room.id);
        final viewer = await room.viewer(room.helper, discussion: discussion);
        final asked = _event(
          await viewer.read(attentionTool),
          'batonAsked',
          discussion ? destination(room.id, 'baton', baton.messageId) : null,
        );
        if (discussion) {
          final link = _link(asked);
          final opened = (await viewer.discussion(
            link.request,
            message: link.id,
          )).single;
          expect(opened['id'], baton.messageId);
          expect(opened['baton'], containsPair('id', baton.id));
        }
      },
    );
  }
});
