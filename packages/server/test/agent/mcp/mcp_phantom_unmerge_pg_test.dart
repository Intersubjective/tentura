@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_phantom_lifecycle_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('unmerge', (fixture) {
  test(
    'undoing a confirmed link restores the original private entry just like the app',
    () async {
      final owner = await actor(fixture(), 'Owner');
      final account = await actor(fixture(), 'Helper');
      await owner.people.voteFor(owner.id, account.id);
      await owner.sees(account.id);
      final person = await owner.people.createPhantom(
        owner.id,
        'Garden helper',
      );
      for (final viaMcp in [true, false]) {
        final proposal = await owner.proposeThroughApp(person, account);
        expect(
          await account.mutate(
            'phantomLinkProposalAnswer',
            'id: "$proposal", confirm: true',
          ),
          isTrue,
        );
        expect(
          jsonRows((await owner.field())['peers']),
          contains(equals({'id': account.id, 'mergedPhantomId': person})),
        );
        if (viaMcp) {
          await owner.apply(unmerge, 'undo', {'phantom_id': person});
        } else {
          expect(
            await owner.mutate('phantomUnmerge', 'phantomId: "$person"'),
            isTrue,
          );
        }
        final field = await owner.field();
        expect(
          jsonRows(field['phantoms']),
          contains(equals({'id': person, 'pendingLinkUserId': null})),
        );
        expect(
          jsonRows(field['peers']).map((row) => row['mergedPhantomId']),
          isNot(contains(person)),
        );
        expect(
          (await owner.person(person))['displayName'],
          readText('Garden helper'),
        );
        expect(
          await owner.sql(
            'SELECT merged_user_id, current_merge_id FROM public.phantom WHERE id = @id',
            {'id': person},
          ),
          [
            {'merged_user_id': null, 'current_merge_id': null},
          ],
        );
      }
    },
  );

  test('an unclaimed entry without a proposal cannot be unmerged', () async {
    final owner = await actor(fixture(), 'Owner');
    final person = await owner.people.createPhantom(owner.id, 'Garden helper');
    final before = await owner.snapshot(claimTables);
    expect(
      (await owner.denied(unmerge, 'undo', {'phantom_id': person}))['code'],
      'phantom_unavailable',
    );
    expect(await owner.snapshot(claimTables), before);
  });
});
