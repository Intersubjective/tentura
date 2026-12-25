@Tags(['pg', 'repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_request_lifecycle_fixture.dart';

Future<void> main() async {
  final skip = await knowledgeHasuraSkipReason();
  await lifecycleTests('archive', (fixture) {
    test(
      'MyWorkInit and MyWorkArchived move only the caller’s card for author and helper',
      () async {
        final f = fixture();
        final id = await f.seed();
        final helper = await writer(
          f.api,
          (await f.data.admitCommitters(id, count: 1)).single,
        );
        final graph = await startKnowledgeHasura(f.api);
        final activeQuery = myWorkQuery('MyWorkInit');
        final archivedQuery = myWorkQuery('MyWorkArchived');
        final archived = <String>{};
        Future<void> checkLists() async {
          for (final viewer in [f.author, helper]) {
            final active = await graph(
              viewer,
              activeQuery,
              variables: {
                'userId': viewer.id,
                'obligationBeaconIds': <String>[],
              },
            );
            final archive = await graph(
              viewer,
              archivedQuery,
              variables: {
                'userId': viewer.id,
              },
            );
            final inArchive = archived.contains(viewer.id);
            final card = containsPair('id', id);
            final nested = containsPair('beacon', card);
            final offered = viewer == helper;
            expect(
              active['authoredNonArchived'],
              !offered && !inArchive ? [card] : isEmpty,
            );
            expect(
              active['helpOfferedNonArchived'],
              offered && !inArchive ? [nested] : isEmpty,
            );
            expect(
              active['archivedIdHints'],
              inArchive
                  ? [
                      {'beacon_id': id},
                    ]
                  : isEmpty,
            );
            expect(archive['archivedRows'], inArchive ? [nested] : isEmpty);
            expect(
              archive['helpOfferedArchived'],
              offered && inArchive ? [nested] : isEmpty,
            );
          }
        }

        await checkLists();
        for (final tool in [archiveTool, unarchiveTool]) {
          for (final who in [f.author, helper]) {
            await f.apply(tool, id, caller: who);
            if (tool == archiveTool) {
              archived.add(who.id);
            } else {
              archived.remove(who.id);
            }
            await checkLists();
          }
        }
      },
      skip: skip,
    );
    test(
      'a Request closed seven days ago moves from active My Work to Archived '
      'for author and helper',
      () async {
        final f = fixture();
        final (id, helper) = await f.closedWithHelper();
        final graph = await startKnowledgeHasura(f.api);
        final card = containsPair('id', id);
        final nested = containsPair('beacon', card);
        Future<void> expectLists({required bool inArchive}) async {
          for (final viewer in [f.author, helper]) {
            final offered = viewer == helper;
            final active = await graph(
              viewer,
              myWorkQuery('MyWorkInit'),
              variables: {
                'userId': viewer.id,
                'obligationBeaconIds': <String>[],
              },
            );
            final archive = await graph(
              viewer,
              myWorkQuery('MyWorkArchived'),
              variables: {'userId': viewer.id},
            );
            expect(
              active['authoredNonArchived'],
              !offered && !inArchive ? [card] : isEmpty,
            );
            expect(
              active['helpOfferedNonArchived'],
              offered && !inArchive ? [nested] : isEmpty,
            );
            expect(archive['archivedRows'], inArchive ? [nested] : isEmpty);
            expect(
              archive['helpOfferedArchived'],
              offered && inArchive ? [nested] : isEmpty,
            );
          }
        }

        await expectLists(inArchive: false);
        await f.ageStatusChange(id, '7 days');
        await f.runTaskWorker();
        await expectLists(inArchive: true);
      },
      skip: skip,
    );
    test(
      'an automatically archived Request restored in the app stays restored',
      () async {
        final f = fixture();
        final (id, helper) = await f.closedWithHelper();
        final graph = await startKnowledgeHasura(f.api);
        final restore = File(
          '../client/lib/features/my_work/data/gql/beacon_unarchive.graphql',
        ).readAsStringSync();
        await f.ageStatusChange(id, '7 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), {f.author.id, helper.id});

        for (final viewer in [f.author, helper]) {
          final result = await graph(
            viewer,
            restore,
            variables: {'beaconId': id, 'userId': viewer.id},
          );
          expect(result['delete_beacon_archived'], {'affected_rows': 1});
        }
        expect(await f.archivedFor(id), isEmpty);
        await f.runTaskWorker();
        expect(await f.archivedFor(id), isEmpty);
        await f.ageStatusChange(id, '37 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), isEmpty);
      },
      skip: skip,
    );
    test(
      'an automatically archived Request restored by an agent stays restored',
      () async {
        final f = fixture();
        final (id, helper) = await f.closedWithHelper();
        await f.ageStatusChange(id, '7 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), {f.author.id, helper.id});

        for (final viewer in [f.author, helper]) {
          await f.apply(unarchiveTool, id, caller: viewer);
        }
        expect(await f.archivedFor(id), isEmpty);
        await f.runTaskWorker();
        expect(await f.archivedFor(id), isEmpty);
        await f.ageStatusChange(id, '37 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), isEmpty);
      },
    );
    test(
      'My Work archive and restore are private, independent and idempotent for author and helper',
      () async {
        final f = fixture();
        final id = await f.seed();
        final helper = await writer(
          f.api,
          (await f.data.admitCommitters(id, count: 1)).single,
        );
        final shared = (await f.effects())..remove('beacon_archived');
        final expected = <String>{};
        Future<void> change(KnowledgeViewer who, String tool) async {
          final rows = await who.rows('beacon_archived');
          final changed = tool == archiveTool
              ? expected.add(who.id)
              : expected.remove(who.id);
          await f.apply(tool, id, caller: who);
          final stored = await f.api.oauth.query(
            'SELECT user_id FROM public.beacon_archived WHERE beacon_id=@id',
            {'id': id},
          );
          expect(stored.map((r) => r.single), unorderedEquals(expected));
          if (!changed) expect(await who.rows('beacon_archived'), rows);
          expect((await f.effects())..remove('beacon_archived'), shared);
          expect(await who.usage(), 0);
        }

        for (final who in [f.author, helper]) {
          await change(who, unarchiveTool);
          await change(who, archiveTool);
          await change(who, archiveTool);
        }
        for (final who in [f.author, helper]) {
          await change(who, unarchiveTool);
          await change(who, unarchiveTool);
        }
      },
    );
    test(
      'unreadable and unknown Requests give the same refusal and no My Work row',
      () async {
        final f = fixture();
        final id = await f.seed();
        await f.api.oauth.query(
          'UPDATE public.beacon SET is_discoverable=false WHERE id=@id',
          {'id': id},
        );
        final outsider = await f.reader(await f.seed());
        for (final tool in [archiveTool, unarchiveTool]) {
          final denied = await f.denied(tool, id, caller: outsider);
          expect(denied, containsPair('code', 'request_unavailable'));
          expect(
            denied,
            await f.denied(tool, generateId('B'), caller: outsider),
          );
        }
      },
    );
  });
}
