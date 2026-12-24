@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_child_fixture.dart';

Future<void> main() => lifecycleTests('child_navigation', (fixture) {
  test(
    'capabilities match app admission and terminal state for the same person',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final member = await admitWriter(f, parent);
      final reader = await f.reader(parent);
      Future<void> check(KnowledgeViewer caller, String? denial) async {
        final app =
            (await caller.graph('beaconHierarchyCapabilities', '''
beaconHierarchyCapabilities(beaconId: "$parent") {
  canListChildren canCreateChild denialCode
}'''))!
                as JsonObject;
        expect(app, {
          'canListChildren': true,
          'canCreateChild': denial == null,
          'denialCode': denial,
        });
        final result = await caller.hierarchy(capabilitiesTool, parent);
        for (final field in app.entries) {
          expect(result, containsPair(field.key, field.value));
        }
      }

      await check(member, null);
      await check(reader, 'notAdmitted');
      await getIt<ClosureCase>().close(authorId: f.author.id, beaconId: parent);
      await check(member, 'parentTerminal');
    },
  );

  test(
    'capabilities conceal foreign drafts and inaccessible parents like unknown ids',
    () async {
      final f = fixture();
      await f.author.expectUnavailableLikeUnknown(capabilitiesTool, [
        await f.data.seed(published: true, foreign: true),
        await f.data.seed(published: false, foreign: true),
      ]);
    },
  );

  test(
    'preview matches the app summary and wraps title, description and owner name as untrusted text',
    () async {
      final f = fixture();
      final child = await appChild(await f.seed(), f.author.id);
      final viewer = await admitWriter(f, child);
      final app =
          (await viewer.graph('beaconChildPreview', '''
beaconChildPreview(beaconId: "$child") {
  beaconId title description status owner { id displayName } needs admittedHelperCount
}'''))!
              as JsonObject;
      final preview = await viewer.hierarchy(childPreviewTool, child);
      expect(hierarchyId(preview), app['beaconId']);
      for (final key in ['title', 'description']) {
        expect(preview[key], readText(app[key]! as String, by: 'other'));
      }
      final owner = app['owner']! as JsonObject;
      final person = preview['owner']! as JsonObject;
      expect(person['id'], owner['id']);
      expect(person['displayName'], readText(owner['displayName']! as String));
      expect(
        preview['status'],
        anyOf(
          app['status'],
          BeaconStatus.fromSmallint(app['status']! as int).name,
        ),
      );
      final needs = preview['needs'];
      expect(
        needs is String ? needs.split(',') : needs,
        unorderedEquals((app['needs']! as String).split(',')),
      );
      expect(app['admittedHelperCount'], 1);
      expect(preview['admittedHelperCount'], app['admittedHelperCount']);
    },
  );

  test(
    'preview conceals hidden, draft and deleted children like unknown ids',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final helper = await admitWriter(f, parent);
      final draft = await appChild(parent, helper.id, draft: true);
      final deleted = await appChild(parent, f.author.id);
      await f.api.oauth.query(
        'UPDATE public.beacon SET status=@status WHERE id=@id',
        {'status': BeaconStatus.deleted.smallintValue, 'id': deleted},
      );
      final hidden = await appChild(await f.seed(), f.author.id);
      expect(await helper.canSee(hidden), isFalse);
      await helper.expectUnavailableLikeUnknown(childPreviewTool, [
        hidden,
        draft,
        deleted,
      ]);
    },
  );

  test(
    'parent reference distinguishes top level from an unavailable edge without leaking its target',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final child = await appChild(parent, f.author.id);
      final reader = await f.reader(child);
      expect(await reader.canSee(child), isTrue);
      expect(await reader.canSee(parent), isFalse);
      final title = (await f.app(parent)).title;
      for (final (viewer, request, state) in [
        (f.author, child, 'available'),
        (f.author, parent, 'none'),
        (reader, child, 'unavailable'),
      ]) {
        final app =
            (await viewer.graph('beaconParentReference', '''
beaconParentReference(beaconId: "$request") { state beaconId title }
'''))!
                as JsonObject;
        expect(app['state'], state);
        final response = await viewer.call(parentTool, {'request_id': request});
        final result = readToolOutput(response);
        expect(result['state'], app['state']);
        if (state == 'available') {
          expect(hierarchyId(result), app['beaconId']);
          expect(result['title'], readText(app['title']! as String));
        } else {
          expect(response.body, isNot(contains(parent)));
          expect(response.body, isNot(contains(title)));
        }
      }
      await reader.expectUnavailableLikeUnknown(parentTool, [
        await appChild(parent, f.author.id),
      ]);
    },
  );
});
