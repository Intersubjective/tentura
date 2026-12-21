@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_phantom_lifecycle_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('link_review', (fixture) {
  late KnowledgeViewer owner;
  late KnowledgeViewer account;
  late String person;
  setUp(() async {
    owner = await actor(fixture(), 'Map owner');
    account = await actor(fixture(), 'Helper', allScopes: true);
    person = await owner.people.createPhantom(owner.id, 'Garden helper');
    await owner.people.voteFor(owner.id, account.id);
    await owner.sees(account.id);
  });

  Future<List<JsonObject>> proposals() => owner.sql(
    '''
SELECT id, state::text AS state FROM public.phantom_link_proposal
WHERE phantom_id = @id AND owner_id = @owner
''',
    {'id': person, 'owner': owner.id},
  );

  Future<void> placeholder({String? pending}) async {
    final field = await owner.field();
    expect(
      jsonRows(field['phantoms']),
      contains(equals({'id': person, 'pendingLinkUserId': pending})),
    );
    expect(
      await owner.sql(
        'SELECT id FROM public.phantom_merge WHERE phantom_id = @id',
        {'id': person},
      ),
      isEmpty,
    );
  }

  Future<String> propose() async {
    await owner.apply(link, 'propose', {
      'phantom_id': person,
      'user_id': account.id,
    });
    final proposal = (await proposals()).single;
    expect(proposal['state'], 'pending');
    await placeholder(pending: account.id);
    final app = await account.appReview();
    final inbox = await account.read(review);
    expect(inbox['acknowledged'], isFalse);
    final entry = jsonRows(app['pendingProposals']).single;
    expect(entry['id'], proposal['id']);
    expect(
      jsonRows(inbox['pendingProposals']).single,
      allOf(
        containsPair('id', entry['id']),
        containsPair('ownerTitle', readText(entry['ownerTitle']! as String)),
      ),
    );
    return entry['id']! as String;
  }

  Future<void> settled() async {
    expect((await account.read(review))['pendingProposals'], isEmpty);
    expect((await account.appReview())['pendingProposals'], isEmpty);
  }

  test(
    'only the proposed account confirming replaces a placeholder on the owner’s Field',
    () async {
      final proposal = await propose();
      await account.apply(answerProposal, 'yes', {
        'id': proposal,
        'answer': 'confirm',
      });
      await settled();
      final field = await owner.field();
      expect(
        jsonRows(field['peers']),
        contains(equals({'id': account.id, 'mergedPhantomId': person})),
      );
      expect(
        jsonRows(field['phantoms']).map((row) => row['id']),
        isNot(contains(person)),
      );
      expect(
        (await owner.denied(link, 'reuse', {
          'phantom_id': person,
          'user_id': account.id,
        }))['code'],
        'phantom_unavailable',
      );
    },
  );

  test('declining a proposed link leaves an unlinked placeholder', () async {
    final proposal = await propose();
    await account.apply(answerProposal, 'no', {
      'id': proposal,
      'answer': 'decline',
    });
    await settled();
    await placeholder();
  });

  test(
    'acknowledging the review clears the MCP prompt but does not answer the proposal',
    () async {
      final proposal = await propose();
      await account.apply(
        acknowledge,
        'seen',
        await account.reviewInput(proposal),
      );
      final next = await account.read(review);
      expect(next['pendingProposals'], isEmpty);
      expect(next['acknowledged'], isTrue);
      final app = await account.appReview();
      expect(app['acknowledged'], isTrue);
      expect(app['pendingProposals'], isEmpty);
      await placeholder(pending: account.id);
    },
  );

  test(
    'unlink before an answer withdraws the pending proposal from both reviews',
    () async {
      await propose();
      await owner.apply(unmerge, 'withdraw', {'phantom_id': person});
      await settled();
      await placeholder();
    },
  );

  for (final conflict in ['joining', 'self', 'blocked']) {
    test(
      'a $conflict link cannot create a proposal or change a pending merge',
      () async {
        if (conflict == 'joining') {
          final claimant = await actor(fixture(), 'Joining guest');
          final code = await owner.personalCode(person);
          expect(
            await claimant.mutate('invitationAccept', 'id: "$code"'),
            isTrue,
          );
          expect(
            await owner.sql(
              'SELECT state::text FROM public.phantom_merge_job WHERE phantom_id = @id',
              {'id': person},
            ),
            [containsPair('state', 'queued')],
          );
        } else if (conflict == 'blocked') {
          await owner.people.ownerWrite(
            account.id,
            'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) VALUES (@a, @b, @a)',
            {'a': account.id, 'b': owner.id},
          );
        }
        final before = await owner.snapshot(claimTables);
        final result = await owner.denied(link, 'refuse', {
          'phantom_id': person,
          'user_id': conflict == 'self' ? owner.id : account.id,
        });
        expect(
          result['code'],
          conflict == 'joining'
              ? 'phantom_joining'
              : isIn(['phantom_unavailable', 'not_found', 'conflict']),
        );
        expect(await proposals(), isEmpty);
        expect(await owner.snapshot(claimTables), before);
      },
    );
  }

  for (final condition in ['foreign', 'settled', 'malformed']) {
    test(
      'a $condition proposal answer is indistinguishable from not found',
      () async {
        final proposal = await owner.proposeThroughApp(person, account);
        if (condition == 'settled') {
          expect(
            await account.mutate(
              'phantomLinkProposalAnswer',
              'id: "$proposal", confirm: false',
            ),
            isTrue,
          );
        }
        final respondent = condition == 'foreign' ? owner : account;
        final before = await owner.snapshot(claimTables);
        final result = await respondent.denied(answerProposal, 'answer', {
          'id': condition == 'malformed' ? 'not-an-id' : proposal,
          'answer': 'confirm',
        });
        expect(result['code'], 'not_found');
        expect(await owner.snapshot(claimTables), before);
      },
    );
  }
});
