@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/use_case/coordination_case.dart';

import 'mcp_child_fixture.dart';

Future<List<Object?>> _notices(Lifecycle f, String parent) async => [
  for (final row in await f.api.oauth.query(
    '''
SELECT system_payload->>'childBeaconId' FROM public.beacon_room_message
WHERE beacon_id = @id AND thread_item_id IS NULL AND system_payload->>'kind' = 'childCreated'
''',
    {'id': parent},
  ))
    row.single,
];

Future<void> main() => lifecycleTests('child_publication', (fixture) {
  test(
    'publishing a draft opens the child with exactly one Discussion notice even after retry',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final helper = await admitWriter(f, parent);
      final child = await helper.draftUnder(parent);
      expect(await _notices(f, parent), isEmpty);
      final result = await helper.publishChild(child);
      expect((await helper.childInApp(child)).publishedAt, isNotNull);
      expect(await _notices(f, parent), [child]);
      final messages = await helper.rows('beacon_room_message');
      expect(await helper.publishChild(child), result);
      expect(await helper.rows('beacon_room_message'), messages);
      expect(await _notices(f, parent), [child]);
    },
  );

  for (final lost in [true, false]) {
    test(
      'publication after ${lost ? 'removal from the room' : 'parent closure'} leaves the draft and Discussion unchanged',
      () async {
        final f = fixture();
        final parent = await f.seed();
        final helper = await admitWriter(f, parent);
        final child = await helper.draftUnder(parent);
        if (lost) {
          await getIt<CoordinationCase>().removeFromRoom(
            beaconId: parent,
            actorUserId: f.author.id,
            offerUserId: helper.id,
            reason: 'Moved away',
          );
        } else {
          await getIt<ClosureCase>().close(
            authorId: f.author.id,
            beaconId: parent,
          );
          expect((await f.app(parent)).status, BeaconStatus.closed);
        }
        final before = await childEffects(f);
        expectMcpRefusal(
          await helper.call(publishTool, {
            'operation_id': 'publish-after-change',
            'request_id': child,
          }),
          lost ? 'request_unavailable' : 'parent_not_coordinatable',
        );
        final draft = await helper.childInApp(child);
        expect(draft.status, BeaconStatus.draft);
        expect(draft.publishedAt, isNull);
        expect(await _notices(f, parent), isEmpty);
        expect(await childEffects(f), before);
      },
    );
  }
});
