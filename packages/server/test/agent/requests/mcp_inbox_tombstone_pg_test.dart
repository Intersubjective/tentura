@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../attention/mcp_reconcile_fixture.dart';

Future<void> main() async {
  String title(int status) =>
      '${statuses[status]} is dismissed once and retains its status in the app';
  final skip = await inboxEvidenceSkipReason([title(3), title(4)]);
  await registerGrantTests('personal_outcomes', (fixture) {
    for (final i in [3, 4]) {
      test(
        title(i),
        () async {
          final v = await actor(
            fixture(),
            (await FactRoom.create(fixture())).author,
          );
          final room = await v.forwarded(status: i);
          final graph = await startKnowledgeHasura(fixture());
          expect(
            (await appInbox(
              graph,
              v,
              room: room.id,
            )).single['tombstone_dismissed_at'],
            isNull,
          );
          await v.apply(tombstone, request(room.id));
          final after = (await appInbox(graph, v, room: room.id)).single;
          expect(after['status'], i);
          final stamp = DateTime.parse(
            after['tombstone_dismissed_at']! as String,
          );
          final card = await v.inboxRow(room.id);
          expect(card['status'], statuses[i]);
          expect(
            DateTime.parse(card['tombstoneDismissedAt']! as String),
            stamp,
          );
          await v.apply(tombstone, request(room.id));
          expect(await appInbox(graph, v, room: room.id), [after]);
        },
        skip: skip,
      );
    }
    test(
      'terminal statuses are neither client-selectable nor reversible',
      () async {
        final v = await actor(
          fixture(),
          (await FactRoom.create(fixture())).author,
        );
        for (final i in statuses.asMap().keys) {
          final room = await v.forwarded(status: i);
          final before = await v.inboxRow(room.id);
          for (final status in i < 3 ? statuses.skip(3) : statuses) {
            await v.refused(setStatus, changeStatus(room.id, status));
            expect(await v.inboxRow(room.id), before);
          }
        }
      },
    );
  });
}
