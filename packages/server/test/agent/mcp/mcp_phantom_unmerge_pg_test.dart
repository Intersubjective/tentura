@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import 'mcp_phantom_lifecycle_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('unmerge', (fixture) {
  for (final via in ['GraphQL', 'MCP', 'privacy']) {
    test('$via: unlinking an invitation cannot silently remove trust', () async {
      final owner = await actor(fixture(), 'Owner');
      final account = await actor(fixture(), 'Guest', allScopes: true);
      final person = await owner.people.createPhantom(owner.id, 'Helper');
      final code = await owner.personalCode(person);
      expect(await account.mutate('invitationAccept', 'id:"$code"'), isTrue);
      await getIt<PhantomMergeCase>().runDue(
        leaseOwner: 'unlink',
        clock: DateTime.timestamp,
      );
      Future<List<JsonObject>> vote() => owner.sql(
        'SELECT amount FROM public.vote_user WHERE subject=@owner AND object=@guest',
        {'owner': owner.id, 'guest': account.id},
      );
      Future<List<JsonObject>> merged() => owner.sql(
        'SELECT id FROM public.phantom WHERE id=@person AND merged_user_id IS NOT NULL',
        {'person': person},
      );
      expect(await merged(), hasLength(1));
      if (via == 'privacy') {
        expect(
          await fixture().graphqlSuccess(
            account.jwt,
            'mutation { phantomLinkProposalRemoveMe }',
            'phantomLinkProposalRemoveMe',
          ),
          isTrue,
        );
        expect(await merged(), isEmpty);
        expect(await vote(), [
          {'amount': 1},
        ]);
        return;
      }
      Future<JsonObject> unlink(bool confirmed) => fixture().graphqlBody(
        owner.jwt,
        'mutation { phantomUnmerge(phantomId:"$person",confirmTrustLoss:$confirmed) }',
      );
      final args = {'phantom_id': person};
      if (via == 'MCP') {
        expect(
          (await owner.denied(unmerge, 'last', args))['code'],
          'last_connection',
        );
      } else {
        expect(
          await unlink(true),
          containsPair('errors', [
            containsPair('extensions', containsPair('code', '1201')),
          ]),
        );
      }
      final other = await actor(fixture(), 'Other');
      await owner.people.voteFor(owner.id, other.id);
      await owner.people.voteFor(other.id, owner.id);
      if (via == 'MCP') {
        expect(
          (await owner.denied(unmerge, 'sole', args))['code'],
          'sole_trust_source',
        );
      } else {
        expect(
          await unlink(false),
          containsPair('errors', [
            containsPair('extensions', containsPair('code', '1202')),
          ]),
        );
      }
      expect(await merged(), hasLength(1));
      expect(await vote(), [
        {'amount': 1},
      ]);
      if (via == 'MCP') {
        await owner.apply(unmerge, 'approved', {
          ...args,
          'confirm_trust_loss': true,
        });
      } else {
        expect(
          await unlink(true),
          containsPair('data', {'phantomUnmerge': true}),
        );
      }
      expect(await merged(), isEmpty);
      expect(await vote(), isEmpty);
    });
  }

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
