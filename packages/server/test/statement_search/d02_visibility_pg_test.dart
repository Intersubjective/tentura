@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import '../support/pg_wait.dart';
import '../support/statement_visibility_fixture.dart';

void main() {
  late StatementVisibilityFixture f;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_STATEMENT_VISIBILITY_TEST_DB',
        defaultNamePrefix: 'tentura_test_statement_visibility',
      ),
    );
    f = StatementVisibilityFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    await f.pg.execute('DROP EXTENSION IF EXISTS pgmer2 CASCADE');
    await f.pg.execute(
      'DROP FUNCTION IF EXISTS public.mr_mutual_scores(text, text)',
    );
  });

  setUp(() async {
    await f.reset();
    for (final (left, right) in allPairs) {
      await f.trust(left, right);
    }
  });

  registerStatementRevocations(() => f);

  test(
    'discovery returns current unwithdrawn revisions to the author and only approved ones to others',
    () async {
      final ab = await f.submit(a, b);
      final db = await f.submit(d, b);
      final pending = await f.submit(a, b, decision: null);
      final declined = await f.submit(a, b, decision: 'declined');
      final withdrawn = await f.submit(a, b);
      final old = await f.submit(a, b);
      final row = (await f.store.readRevision(withdrawn.revisionId))!;
      await f.store.withdraw(statementId: row.statementId, actorId: a);
      final previous = (await f.store.readRevision(old.revisionId))!;
      final edit = await f.store.revise(
        authorId: a,
        statementId: previous.statementId,
        text: 'Changed wording',
        submissionKey: 'edited',
      );
      final removed = await f.submit(a, b);
      await f.store.removeApproval(removed.revisionId);
      final batch = [
        ab,
        db,
        pending,
        declined,
        removed,
        withdrawn,
        old,
        (authorId: a, subjectId: b, revisionId: edit.revisionId),
      ];
      await f.expectRead(c, batch, [ab, db, old]);
      await f.expectRead(a, batch, [
        ab,
        db,
        pending,
        declined,
        removed,
        batch.last,
      ]);
    },
  );

  for (final pair in requiredPairs) {
    final (ego, peer) = pair;
    final name = '${label(ego)} seeing ${label(peer)}';
    test(
      'losing only $name removes exactly the dependent statements',
      () async {
        final ab = await f.submit(a, b);
        final db = await f.submit(d, b);
        await f.expectRead(c, [ab, db], [ab, db]);
        await f.disconnect(ego, peer);
        await f.expectPairs('', except: pair);
        await f.expectRead(c, [ab, db], [if (pair != (c, b)) db]);
      },
    );

    test('an active Request bond cannot substitute for $name', () async {
      final ab = await f.submit(a, b);
      final db = await f.submit(d, b);
      await f.disconnect(ego, peer);
      await f.bond(ego, peer);
      await f.expectPairs('', except: pair);
      expect(
        await f.people.personVisiblePeerIds(
          viewerId: ego,
          peerIds: [peer],
          context: '',
        ),
        {peer},
      );
      await f.expectRead(c, [ab, db], [if (pair != (c, b)) db]);
    });
  }

  test(
    'loss of subject visibility suspends every viewer and restores the original approval',
    () async {
      final ab = await f.submit(a, b);
      final original = (await f.store.readRevision(ab.revisionId))!;
      expect(original.decidedAt, isNotNull);
      Future<List<String>> decisions() async => [
        for (final row in await f.pg.execute('''
SELECT to_jsonb(t)::text FROM public.statement_decision t ORDER BY revision_id
'''))
          row.single! as String,
      ];
      final before = await decisions();
      expect(before, hasLength(1));
      Future<void> expectOriginal() async {
        for (final viewer in [c, d]) {
          final row = (await f.read(viewer, [ab])).single;
          expect(row.statementId, original.statementId);
          expect(row.revisionId, original.revisionId);
          expect(row.text, original.text);
          expect(row.decision, 'approved');
          expect(row.decidedAt, original.decidedAt);
        }
      }

      await expectOriginal();
      await f.disconnect(b, a);
      await f.expectPairs('', except: (b, a));
      for (final viewer in [c, d]) {
        await f.expectRead(viewer, [ab], []);
      }
      expect(await decisions(), before);
      await f.trust(b, a);
      await expectOriginal();
      expect(await decisions(), before);
    },
  );

  test(
    'published self-description needs viewer visibility but not self visibility',
    () async {
      final self = await f.submit(b, b);
      final ab = await f.submit(a, b);
      final batch = [self, ab];
      await f.expectRead(c, batch, batch);
      await f.disconnect(b, a);
      await f.expectRead(c, batch, [self]);
      await f.trust(b, a);
      await f.disconnect(c, b);
      await f.expectRead(c, batch, []);
      await f.trust(c, b);
      for (final (from, to) in [(c, b), (b, c)]) {
        await f.block(from, to);
        await f.expectRead(c, batch, []);
        await f.unblock(from, to);
        await f.expectRead(c, batch, batch);
      }
    },
  );

  test(
    'the seeker can discover their approved words about other visible people only',
    () async {
      final ab = await f.submit(a, b);
      final cb = await f.submit(c, b);
      final batch = [ab, cb, await f.submit(a, c), await f.submit(c, c)];
      await f.expectRead(d, batch, batch);
      await f.expectRead(c, batch, [ab, cb]);
      for (final (from, to) in [(c, b), (b, c)]) {
        await f.block(from, to);
        await f.expectRead(c, batch, []);
        await f.unblock(from, to);
      }
      await f.disconnect(c, b);
      await f.expectRead(c, batch, []);
    },
  );

  for (final policy in [Access.owner, Access.self, Access.review]) {
    test(
      '${policy.name} access belongs only to the appropriate party and is independent of discovery',
      () async {
        final approved = await f.submit(a, b);
        final pending = await f.submit(a, b, decision: null);
        final self = await f.submit(b, b);
        final authored = [approved, pending];
        final batch = [...authored, self];
        await f.expectRead(c, batch, [], policy: policy);
        await f.expectRead(c, [approved, self], [approved, self]);
        await f.expectRead(
          policy == Access.review ? a : b,
          authored,
          [],
          policy: policy,
        );
        Future<void> checkAccess({required bool reviewable}) =>
            switch (policy) {
              Access.owner => f.expectRead(a, batch, authored, policy: policy),
              Access.self => f.expectRead(b, [self], [self], policy: policy),
              Access.review => f.expectRead(
                b,
                authored,
                reviewable ? authored : [],
                policy: policy,
              ),
              Access.discovery => throw StateError(
                'Not a management operation',
              ),
            };
        await checkAccess(reviewable: true);
        for (final peer in [a, b, d]) {
          await f.disconnect(c, peer);
        }
        await checkAccess(reviewable: true);
        await f.disconnect(b, a);
        await checkAccess(reviewable: false);
        await f.trust(b, a);
        for (final (from, to) in [(b, a), (a, b)]) {
          await f.block(from, to);
          await checkAccess(reviewable: false);
          await f.unblock(from, to);
          await checkAccess(reviewable: true);
        }
      },
    );
  }

  test(
    'missing MeritRank denies unresolved reach even with a bond but keeps explicit trust',
    () async {
      final ab = await f.submit(a, b);
      final db = await f.submit(d, b);
      final absent = await f.pg.execute(
        "SELECT to_regprocedure('public.mr_mutual_scores(text,text)') IS NULL",
      );
      expect(absent.single.single, isTrue);
      await f.disconnect(b, a);
      await f.bond(b, a);
      await f.expectRead(c, [ab], []);
      await f.expectRead(c, [ab, db], [db]);
    },
  );

  test(
    'an eligibility SQL error aborts the entire read instead of returning candidates',
    () async {
      final ab = await f.submit(a, b);
      await f.expectRead(c, [ab], [ab]);
      final definition = await f.pg.execute(
        "SELECT pg_get_functiondef('public.block_hides(text,text)'::regprocedure)",
      );
      await f.pg.execute(r'''
CREATE OR REPLACE FUNCTION public.block_hides(_a text, _b text)
RETURNS boolean LANGUAGE plpgsql STABLE AS $$
BEGIN
  RAISE EXCEPTION 'block lookup failed' USING ERRCODE = 'P0099';
END $$
''');
      try {
        await expectLater(
          f.read(c, [ab]),
          throwsA(
            predicate<Object>(
              (error) =>
                  error.toString().contains('block lookup failed') ||
                  error.toString().contains('P0099'),
              'the injected block lookup failure, including when wrapped',
            ),
          ),
        );
      } finally {
        await f.pg.execute(definition.single.single! as String);
      }
      await f.expectRead(c, [ab], [ab]);
    },
  );

  group('one snapshot per batch', () {
    for (final change in ['block', 'trust removal']) {
      test(
        'a concurrent $change takes effect only on the next discovery read',
        () async {
          final ab = await f.submit(a, b);
          final db = await f.submit(d, b);
          final self = await f.submit(b, b);
          final batch = [ab, db, self];
          await f.db.withConnectionScope(() async {
            String? scoresAfterCommit;
            f.counter.afterFirstSelect = () async {
              // Atomically change both the subject and viewer gates. Neither
              // order of checking them may yield a partially revoked result.
              if (change == 'block') {
                await f.pg.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$b', '$a', '$a'), ('$c', '$b', '$b')
''');
              } else {
                await f.pg.execute('''
DELETE FROM public.vote_user WHERE (subject, object) IN
  (('$b', '$a'), ('$a', '$b'), ('$c', '$b'), ('$b', '$c'))
''');
              }
              scoresAfterCommit = await scoreState(f.pg);
            };
            try {
              await f.expectRead(c, batch, batch).timeout(kCompletionWait);
              expect(
                scoresAfterCommit,
                isNotNull,
                reason: 'No database snapshot observed',
              );
              expect(await scoreState(f.pg), scoresAfterCommit);
            } finally {
              f.counter.afterFirstSelect = null;
            }
            await f.expectRead(c, batch, []);
            await f.expectRead(d, batch, [db, self]);
            expect(await scoreState(f.pg), scoresAfterCommit);
            if (change == 'block') {
              await f.unblock(b, a);
            } else {
              await f.trust(b, a);
            }
            await f.expectRead(d, batch, batch);
            await f.expectRead(c, batch, []);
          });
        },
      );
    }
  }, tags: ['multi-connection']);

  test(
    'a reused connection isolates viewer grants and denials after changes',
    () async {
      final ab = await f.submit(a, b);
      await f.db.withConnectionScope(() async {
        await f.expectRead(c, [ab], [ab]);
        await f.block(d, a);
        await f.expectRead(d, [ab], []);
        await f.expectRead(c, [ab], [ab]);
        await f.unblock(d, a);
        await f.disconnect(c, b);
        await f.expectRead(c, [ab], []);
        await f.expectRead(d, [ab], [ab]);
        await f.expectRead(c, [ab], []);
        await f.trust(c, b);
        await f.expectRead(c, [ab], [ab]);
      });
    },
  );
}
