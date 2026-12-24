@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart' show requireRpcError;
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_child_fixture.dart';

/// Traverse both cursor streams independently; only their visible rows and
/// page boundaries must match. The client must be able to use its own cursor.
Future<List<JsonObject>> _pages(
  KnowledgeViewer viewer,
  String parent,
  List<String> expected, {
  String group = 'active',
}) async {
  String? appAfter;
  String? cursor;
  final pages = <JsonObject>[];
  for (final (index, id) in expected.indexed) {
    final app =
        (await viewer.graph('beaconChildren', '''
beaconChildren(parentBeaconId: "$parent", group: "$group", first: 1${appAfter == null ? '' : ', after: "$appAfter"'}) {
  nextCursor summaries { beaconId title isTombstone }
}'''))!
            as JsonObject;
    final row = jsonRows(app['summaries']).single;
    expect(row['beaconId'], id);
    final page = await viewer.hierarchy(descendantsTool, parent, {
      if (group != 'active') 'group': group,
      'limit': 1,
      'cursor': ?cursor,
    });
    pages.add(page);
    final child = jsonRows(page['items']).single;
    expect(hierarchyId(child), row['beaconId']);
    if (group == 'deleted') {
      expect(row['isTombstone'], isTrue);
      expect(child['title'], isNull);
    } else {
      expect(child['title'], readText(row['title']! as String));
    }
    expect(page, contains('nextCursor'));
    appAfter = app['nextCursor'] as String?;
    cursor = page['nextCursor'] as String?;
    expect(appAfter != null, index < expected.length - 1);
    expect(cursor != null, appAfter != null);
    if (cursor != null) expect(cursor, isNotEmpty);
  }
  return pages;
}

Future<void> main() => lifecycleTests('child_pages', (fixture) {
  test(
    'app and MCP pages agree on newest direct children, finished work and title-free tombstones',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final author = f.author;
      final oldest = await appChild(parent, author.id);
      final nested = await appChild(oldest, author.id);
      final middle = await author.draftUnder(parent);
      await author.publishChild(middle);
      final newest = await appChild(parent, author.id);
      final draft = await appChild(parent, author.id, draft: true);
      final finished = <String>[];
      final deleted = <String>[];
      final deletedTitles = <String>[];
      for (var i = 0; i < 2; i++) {
        final done = await appChild(parent, author.id);
        await f.data.closeInApp(done, count: 1);
        finished.insert(0, done);
        final removed = await appChild(parent, author.id);
        deletedTitles.add((await f.app(removed)).title);
        await f.api.oauth.query(
          'UPDATE public.beacon SET status=@status WHERE id=@id',
          {'status': BeaconStatus.deleted.smallintValue, 'id': removed},
        );
        deleted.insert(0, removed);
      }
      final active = await _pages(author, parent, [newest, middle, oldest]);
      expect(active.toString(), isNot(contains(nested)));
      expect(active.toString(), isNot(contains(draft)));
      await _pages(author, oldest, [nested]);
      await _pages(author, parent, finished, group: 'finished');
      final tombstones = await _pages(
        author,
        parent,
        deleted,
        group: 'deleted',
      );
      for (final title in deletedTitles) {
        expect(title, isNotEmpty);
        expect(tombstones.toString(), isNot(contains(title)));
      }
    },
  );

  test(
    'hidden children affect neither the visible rows nor the continuation cursor',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final members = await f.data.admitCommitters(parent, count: 2);
      final viewer = await writer(f.api, members.first);
      final oldest = await appChild(parent, f.author.id);
      final newest = await appChild(parent, f.author.id);
      await TrustPeoplePgFixture(f.api, members.last).seedBlock(viewer.id);
      final before = await _pages(viewer, parent, [newest, oldest]);
      final hidden = await appChild(parent, members.last);
      expect(await viewer.canSee(hidden), isFalse);
      final after = await _pages(viewer, parent, [newest, oldest]);
      expect(after, before);
      expect(after.toString(), isNot(contains(hidden)));
    },
  );

  test(
    'an active continuation cannot be used with another parent or another group',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final other = await f.seed();
      final first = await appChild(parent, f.author.id);
      final next = await appChild(parent, f.author.id);
      final pages = await _pages(f.author, parent, [next, first]);
      for (final (id, group) in [
        (other, 'active'),
        (parent, 'finished'),
        (parent, 'deleted'),
      ]) {
        requireRpcError(
          await f.author.call(descendantsTool, {
            'request_id': id,
            'cursor': pages.first['nextCursor'],
            'group': group,
            'limit': 1,
          }),
          -32602,
        );
      }
    },
  );

  test(
    'an unreadable parent is unavailable rather than an empty page',
    () async {
      final f = fixture();
      final reader = await f.reader(await f.seed());
      final parent = await f.seed();
      await appChild(parent, f.author.id);
      await reader.expectUnavailableLikeUnknown(descendantsTool, [parent]);
    },
  );
});
