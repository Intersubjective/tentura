@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;

import '../../support/query_counter.dart';
import 'mcp_activity_fixture.dart';

enum _ListView {
  activity(activityTool),
  receipts(activityTool),
  work(workTool),
  offers(offersTool),
  section(stateTool);

  const _ListView(this.tool);
  final String tool;
  bool get scoped => tool == activityTool || tool == stateTool;
  JsonObject args(String request, int limit, [String? cursor]) => {
    if (scoped) 'request_id': request,
    if (this == receipts) 'view': 'receipts',
    if (this == section) ...{
      'expand': ['activity'],
      'activity_limit': limit,
      'activity_cursor': ?cursor,
    } else ...{
      'limit': limit,
      'cursor': ?cursor,
    },
  };

  Future<JsonObject> page(
    KnowledgeViewer user,
    String request,
    int size, [
    String? cursor,
  ]) async {
    final output = await user.read(tool, args(request, size, cursor));
    return this == section ? output['activity']! as JsonObject : output;
  }
}

Future<void> main() => registerGrantTests('activity_paging', (fixture) {
  setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());
  for (final view in _ListView.values) {
    test(
      '${view.name} walks once, rejects out-of-range limits and binds every continuation',
      () async {
        final room = await PlanRoom.create(fixture());
        final viewer = await room.viewer(room.helper);
        final other = await FactRoom.create(room.api, owner: viewer.id);
        if (view == _ListView.offers) {
          await _invitations(viewer, 3);
        }
        for (final limit in [0, 101]) {
          invalidParams(
            await viewer.call(view.tool, view.args(room.id, limit)),
          );
        }
        final expected = ids(await view.page(viewer, room.id, 100)).toList();
        expect(expected.length, greaterThan(1));
        expect(expected, everyElement(isA<String>()));
        expect(expected.toSet(), hasLength(expected.length));
        final walked = <Object?>[];
        String? cursor;
        for (var index = 0; index < expected.length; index++) {
          final page = await view.page(viewer, room.id, 1, cursor);
          walked.add(items(page).single['id']);
          expect(page, contains('nextCursor'));
          cursor = page['nextCursor'] as String?;
          if (index == expected.length - 1) {
            expect(cursor, isNull);
          } else {
            expect(cursor, isNotEmpty);
          }
          if (index != 0) continue;
          final another = await reader(room.api, viewer.id);
          expect(another.grant, isNot(viewer.grant));
          invalidParams(
            await another.call(view.tool, view.args(room.id, 1, cursor)),
          );
          if (view.scoped) {
            invalidParams(
              await viewer.call(view.tool, view.args(other.id, 1, cursor)),
            );
          }
          for (final foreign in _ListView.values.where((v) => v != view)) {
            invalidParams(
              await viewer.call(foreign.tool, foreign.args(room.id, 1, cursor)),
            );
          }
        }
        expect(walked, expected);
      },
    );

    test(
      '${view.name} uses as many SQL statements for twenty items as for one',
      () async {
        final api = fixture();
        final room = await PlanRoom.create(api, revisions: 0);
        final viewer = await room.viewer(room.author);
        switch (view) {
          case _ListView.work:
            for (var i = 0; i < 20; i++) {
              await FactRoom.create(api, owner: viewer.id);
            }
          case _ListView.offers:
            await _invitations(viewer, 20);
          case _ListView.receipts:
            for (var i = 0; i < 20; i++) {
              await room.offer.volunteer('Volunteer $i');
            }
          case _ListView.section || _ListView.activity:
            for (var i = 1; i <= 20; i++) {
              await room.save(i);
            }
        }
        final count = QueryCounter();
        final db = TenturaDb.scoped(
          getIt<MainDbPool>(),
          scopeInterceptor: () => count,
        );
        addTearDown(db.close);
        await view.page(viewer, room.id, 1);
        Future<int> measure(int size) async {
          count.reset();
          final page = await db.withConnectionScope(
            () => view.page(viewer, room.id, size),
          );
          expect(items(page), hasLength(size));
          expect(count.count, greaterThan(0));
          return count.count;
        }

        expect(await measure(20), await measure(1));
      },
    );
  }
});

Future<void> _invitations(KnowledgeViewer viewer, int count) async {
  final people = PeopleReadPgFixture(viewer.mcp);
  final sender = await people.createUser('Sender');
  await people.voteFor(sender, viewer.id);
  await people.voteFor(viewer.id, sender);
  for (var i = 0; i < count; i++) {
    final request = await FactRoom.create(viewer.mcp, owner: sender);
    await share(sender, request.id, viewer.id);
  }
}
