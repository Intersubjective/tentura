@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_child_fixture.dart'
    show ChildViewer, childPreviewTool, hierarchyId, parentTool, writer;
import 'mcp_plan_fixture.dart';

Future<void> main() async {
  await _registerPublishedChildLinks();
  await _registerPlanLinks();
}

Future<void>
_registerPublishedChildLinks() => registerGrantTests('published_child_links', (
  fixture,
) {
  test(
    'a step links to the published child and back for every Plan reader who can read it, never to a draft',
    () async {
      final room = await PlanRoom.create(fixture());
      final creator = await writer(fixture(), room.helper);
      final reader = await room.viewer(room.member);
      final child = await creator.draftUnder(room.id);
      Future<List<JsonObject>> links(KnowledgeViewer viewer) async {
        final plan = await viewer.plan(room.id, step: room.a.id);
        expect(jsonRows(plan['steps']).single['id'], room.a.id);
        return jsonRows((plan['links']! as JsonObject)['items']);
      }

      expect(await links(creator), isEmpty);
      expect(await links(reader), isEmpty);
      await creator.publishChild(child);
      final link = (await links(creator)).single;
      expect(link, containsPair('kind', 'child'));
      expect(link['id'], child);
      final preview = await creator.hierarchy(
        childPreviewTool,
        link['id']! as String,
      );
      expect(hierarchyId(preview), child);
      final back = await creator.hierarchy(parentTool, hierarchyId(preview));
      expect(back['state'], 'available');
      expect(hierarchyId(back), room.id);
      expect(await reader.canSee(child), isTrue);
      expect((await links(reader)).single['id'], child);
    },
  );

  test(
    'a Plan reader who cannot read the published child gets the step without its link',
    () async {
      final room = await PlanRoom.create(fixture());
      final creator = await writer(fixture(), room.helper);
      final reader = await room.viewer(room.member);
      final child = await creator.draftUnder(room.id);
      await creator.publishChild(child);
      expect(await reader.canSee(child), isTrue);
      await TrustPeoplePgFixture(fixture(), creator.id).seedBlock(reader.id);
      expect(await reader.canSee(child), isFalse);
      expect(await reader.canSee(room.id), isTrue);
      final plan = await reader.plan(room.id, step: room.a.id);
      expect(jsonRows(plan['steps']).single['id'], room.a.id);
      expect((plan['links']! as JsonObject)['items'], isEmpty);
      expect(plan.toString(), isNot(contains(child)));
      final own = await creator.plan(room.id, step: room.a.id);
      expect(
        jsonRows((own['links']! as JsonObject)['items']).single['id'],
        child,
      );
    },
  );
});

Future<void> _registerPlanLinks() => registerGrantTests('plan_links', (
  fixture,
) {
  for (final discussion in [true, false]) {
    test(
      'only visible children ${discussion ? 'and active Batons' : 'without Batons for a Request-only grant'} appear in Plan links',
      () async {
        final room = await PlanRoom.create(fixture());
        final visible = await room.child(1, recipient: room.helper);
        final blocked = await PeopleReadPgFixture(
          fixture(),
        ).createUser('Other organizer');
        final hidden = await room.child(2, owner: blocked);
        await TrustPeoplePgFixture(fixture(), blocked).seedBlock(room.helper);
        final batons = getIt<RoomBatonCase>();
        final asks = [
          for (final text in ['Collect keys', 'Bring books', 'Cancelled trip'])
            await batons.create(
              actorId: room.author,
              beaconId: room.id,
              text: text,
              candidates: [(userId: room.helper, tier: 1)],
            ),
        ];
        final taken = asks[1];
        await batons.respond(
          actorId: room.helper,
          batonId: taken.id,
          canHelp: true,
        );
        await batons.select(
          actorId: room.author,
          batonId: taken.id,
          userId: room.helper,
        );
        await batons.cancel(actorId: room.author, batonId: asks.last.id);
        final reader = await room.viewer(room.helper, discussion: discussion);
        final state = await reader.read('tentura_request_state', {
          'request_id': room.id,
          'expand': ['links'],
        });
        final expected = {
          asks.first.messageId: 'collecting',
          taken.messageId: 'taken',
        };
        final stateLinks = jsonRows((state['links']! as JsonObject)['items']);
        expect(state.toString(), isNot(contains(hidden)));
        expect(state.toString(), isNot(contains(asks.last.messageId)));
        final child = stateLinks
            .where((link) => link['kind'] == 'child')
            .single;
        expect(
          child,
          allOf(
            containsPair('id', visible),
            containsPair('kind', 'child'),
            contains('status'),
            contains('title'),
          ),
        );
        expect(
          stateLinks
              .where((link) => link['kind'] == 'baton')
              .map((link) => link['messageId']),
          unorderedEquals(discussion ? expected.keys : <String>[]),
        );
        expect(
          stateLinks,
          hasLength(discussion ? 1 + expected.length : 1),
        );
        final links = <JsonObject>[];
        String? cursor;
        for (var i = 0; i < (discussion ? 3 : 1); i++) {
          final plan = await reader.plan(room.id, limit: 1, cursor: cursor);
          expect(plan.toString(), isNot(contains(hidden)));
          expect(plan.toString(), isNot(contains(asks.last.messageId)));
          final page = plan['links']! as JsonObject;
          expect(page.keys, unorderedEquals(['items', 'nextCursor']));
          links.add(jsonRows(page['items']).single);
          if (discussion && i < 2) {
            cursor = more(page);
          } else {
            expect(page['nextCursor'], isNull);
          }
        }
        expect(links.where((link) => link['kind'] == 'child').single, child);
        final ids = links
            .where((link) => link['kind'] == 'baton')
            .map((link) => link['messageId']! as String);
        expect(ids, unorderedEquals(discussion ? expected.keys : <String>[]));
        for (final id in ids) {
          final message = (await reader.discussion(
            room.id,
            message: id,
          )).single;
          expect(message['id'], id);
          expect(message['baton'], containsPair('status', expected[id]));
        }
      },
    );
  }

  test(
    'links default to fifty and cap each page at one hundred visible children',
    () async {
      final room = await PlanRoom.create(fixture());
      final ids = [for (var i = 1; i <= 101; i++) await room.child(i)];
      final reader = await room.viewer(room.author);
      for (final limit in [null, 100]) {
        final result = await reader.plan(room.id, limit: limit);
        final page = result['links']! as JsonObject;
        expect(page.keys, unorderedEquals(['items', 'nextCursor']));
        final rows = jsonRows(page['items']);
        expect(rows, hasLength(limit ?? 50));
        expect(rows.map((item) => item['id']), everyElement(isIn(ids)));
        more(page);
      }
    },
  );
});
