@Tags(['pg', 'repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_request_lifecycle_fixture.dart';

// Exercise the client's actual filters, joins and aliases, projecting only
// IDs in the card fragments so unrelated ranking reads are not required.
String _myWorkQuery(String operation) {
  final source = File(
    '../client/lib/features/my_work/data/gql/my_work_fetch.graphql',
  ).readAsStringSync();
  final query = source
      .split(RegExp('^query ', multiLine: true))
      .singleWhere((q) => q.startsWith('$operation('));
  return '''
query $query
fragment BeaconModelWithHelpOfferUsers on beacon { id }
fragment UserModel on user { id }
''';
}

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
        final activeQuery = _myWorkQuery('MyWorkInit');
        final archivedQuery = _myWorkQuery('MyWorkArchived');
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
