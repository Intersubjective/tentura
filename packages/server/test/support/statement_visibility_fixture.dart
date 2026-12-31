import 'package:drift/drift.dart' show QueryExecutor;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/person_visibility_repository.dart';
import 'package:tentura_server/data/repository/statement_repository.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import 'disposable_pg_target.dart';
import 'query_counter.dart';

const a = 'Ustatement00A';
const b = 'Ustatement00B';
const c = 'Ustatement00C';
const d = 'Ustatement00D';
const actors = [a, b, c, d];
const requiredPairs = [(b, a), (c, a), (c, b)];
const allPairs = [...requiredPairs, (d, a), (d, b), (c, d)];

String label(String id) => id.substring(id.length - 1);

typedef Candidate = ({String authorId, String subjectId, String revisionId});

enum Access { discovery, owner, self, review }

/// Hold the result of the first real SELECT until the independent writer
/// commits. A single statement already has its complete snapshot; additional
/// statements in the same read must still see that snapshot. This does not
/// depend on the name, argument order or inlining of any SQL predicate.
final class StatementReadCounter extends QueryCounter {
  Future<void> Function()? afterFirstSelect;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    final commit = afterFirstSelect;
    afterFirstSelect = null;
    await commit?.call();
    return rows;
  }
}

/// A writes about B; C seeks help; D can be a second author or viewer.
/// The writer commits separately from the repository connection. Candidates
/// deliberately survive revocation and account deletion on the caller's side.
class StatementVisibilityFixture {
  StatementVisibilityFixture(this.session);

  final DisposablePgWriterSession session;
  Connection get pg => session.writer;
  final counter = StatementReadCounter();
  late final db = TenturaDb(
    session.target.databaseEnv,
    scopeInterceptor: () => counter,
  );
  late final people = PersonVisibilityRepository(db);
  late final store = StatementRepository(db);
  var _submission = 0;

  Future<void> reset() async {
    await pg.execute('TRUNCATE public."user" CASCADE');
    await pg.execute('DELETE FROM public.person_visible_set_cache');
    await insertUsers(actors);
  }

  Future<void> insertUsers(List<String> ids) => pg.execute(
    Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT id, id, 'pk-' || id FROM unnest(CAST(@ids AS text[])) AS u(id)
'''),
    parameters: {'ids': TypedValue(Type.textArray, ids)},
  );

  Future<Candidate> submit(
    String author,
    String subject, {
    String? decision = 'approved',
  }) async {
    final ids = await store.create(
      authorId: author,
      subjectId: subject,
      text: 'PostgreSQL help ${++_submission}',
      submissionKey: 'submission-$_submission',
    );
    if (decision != null) {
      await store.decide(
        statementId: ids.statementId,
        revisionId: ids.revisionId,
        decision: decision,
      );
    }
    return (authorId: author, subjectId: subject, revisionId: ids.revisionId);
  }

  Future<void> trust(String left, String right) => pg.execute('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES ('$left', '$right', 1), ('$right', '$left', 1)
''');

  Future<void> disconnect(String left, String right) => pg.execute('''
DELETE FROM public.vote_user WHERE (subject, object) IN
  (('$left', '$right'), ('$right', '$left'))
''');

  Future<void> block(String from, String to) => pg.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$from', '$to', '$to')
''');

  Future<void> unblock(String from, String to) => pg.execute('''
DELETE FROM public.user_block WHERE blocker_id = '$from' AND blocked_id = '$to'
''');

  Future<void> bond(String owner, String helper) async {
    await pg.execute('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('BstShared0001', '$owner', 'Shared work', 'Help',
        ${BeaconKind.request.value}, ${BeaconStatus.open.smallintValue}, false, now())
''');
    await pg.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('BstShared0001', '$helper', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted})
''');
    expect(await people.bondPeerIds(viewerId: owner), contains(helper));
  }

  Future<void> expectPairs(String context, {(String, String)? except}) async {
    for (final pair in allPairs) {
      final (ego, peer) = pair;
      expect(
        await people.mutuallyVisiblePeerIds(
          viewerId: ego,
          peerIds: [peer],
          context: context,
        ),
        pair == except ? isEmpty : equals({peer}),
        reason: '${label(ego)} seeing ${label(peer)} in $context',
      );
    }
  }

  Future<List<StatementRevisionView>> read(
    String viewer,
    List<Candidate> candidates, {
    String context = '',
    Access policy = Access.discovery,
  }) => db.withConnectionScope(
    () {
      final readBatch = switch (policy) {
        Access.discovery => people.discoverStatements,
        Access.owner => people.readOwnedStatements,
        Access.self => people.readSelfDescriptions,
        Access.review => people.readStatementsForReview,
      };
      return readBatch(
        viewerId: viewer,
        context: context,
        candidates: List.unmodifiable(candidates),
      );
    },
    actorUserId: viewer,
  );

  Future<void> expectRead(
    String viewer,
    List<Candidate> candidates,
    List<Candidate> expected, {
    String context = '',
    Access policy = Access.discovery,
  }) async {
    final rows = await read(
      viewer,
      candidates,
      context: context,
      policy: policy,
    );
    expect(
      rows.map(
        (r) => (
          authorId: r.authorId,
          subjectId: r.subjectId,
          revisionId: r.revisionId,
        ),
      ),
      unorderedEquals(expected),
      reason: '$policy as ${label(viewer)} in $context',
    );
  }
}

Future<String> scoreState(Connection pg) async {
  final result = await pg.execute('''
SELECT jsonb_build_array(
  (SELECT jsonb_agg(v ORDER BY subject, object) FROM public.vote_user v),
  (SELECT jsonb_agg(e ORDER BY subject, object) FROM public.user_trust_edge e),
  (SELECT jsonb_agg(p ORDER BY id) FROM public.mr_publish_epoch p)
)::text
''');
  return result.single.single! as String;
}

/// Run exactly the same revocations over explicit trust and over real scores.
void registerStatementRevocations(
  StatementVisibilityFixture Function() fixture, {
  String context = '',
  Future<void> Function(String deleted)? verifyStaleScores,
}) {
  for (final (left, right) in requiredPairs) {
    for (final (from, to) in [(left, right), (right, left)]) {
      test(
        '${label(from)} blocking ${label(to)} hides the attribution until unblocked',
        () async {
          final f = fixture();
          final ab = await f.submit(a, b);
          final db = await f.submit(d, b);
          final candidates = [ab, db];
          await f.expectRead(c, candidates, candidates, context: context);
          await f.block(from, to);
          // Blocking must not need a simultaneous trust or score change.
          final mutual = await f.pg.execute(
            "SELECT public.person_are_mutually_visible('$left', '$right', '$context')",
          );
          expect(mutual.single.single, isTrue);
          await f.expectRead(c, candidates, [
            if ((left, right) != (c, b)) db,
          ], context: context);
          await f.unblock(from, to);
          await f.expectRead(c, candidates, candidates, context: context);
        },
      );
    }
  }

  for (final deleted in [a, b, c]) {
    test(
      'missing ${label(deleted)} denies an otherwise intact approved candidate with stale reach',
      () async {
        final f = fixture();
        final ab = await f.submit(a, b);
        final other = await f.submit(d, deleted == b ? a : b);
        // Isolate the identity gate from normal cascading deletion (tested
        // separately below). Only the disposable writer bypasses FK triggers,
        // for this transaction alone. Keep the revision and the trust graph.
        await f.pg.runTx((tx) async {
          await tx.execute('SET LOCAL session_replication_role = replica');
          await tx.execute(
            '''DELETE FROM public."user" WHERE id = '$deleted' ''',
          );
        });
        final state = await f.pg.execute('''
SELECT NOT EXISTS (SELECT 1 FROM public."user" WHERE id = '$deleted')
  AND EXISTS (
    SELECT 1 FROM public.attributed_statement s
    JOIN public.statement_decision d ON d.revision_id = s.current_revision_id
    WHERE s.current_revision_id = '${ab.revisionId}' AND d.decision = 'approved'
  )
''');
        expect(state.single.single, isTrue);
        await verifyStaleScores?.call(deleted);
        if (verifyStaleScores == null) {
          for (final (ego, peer) in requiredPairs) {
            final trust = await f.pg.execute(
              "SELECT public.person_reciprocal_explicit_trust('$ego', '$peer')",
            );
            expect(trust.single.single, isTrue);
          }
        }
        await f.expectRead(
          c,
          [ab, other],
          [if (deleted != c) other],
          context: context,
        );
        if (deleted == c) {
          await f.expectRead(d, [ab], [ab], context: context);
        }
      },
    );

    test(
      'deleting ${label(deleted)} denies stale IDs but preserves unrelated discovery',
      () async {
        final f = fixture();
        final ab = await f.submit(a, b);
        final other = await f.submit(d, deleted == b ? a : b);
        final batch = [ab, other];
        await f.expectRead(c, batch, batch, context: context);
        await f.pg.execute('DELETE FROM public."user" WHERE id = \'$deleted\'');
        await verifyStaleScores?.call(deleted);
        if (deleted == c) {
          await f.expectRead(c, batch, [], context: context);
          await f.expectRead(d, batch, batch, context: context);
        } else {
          await f.expectRead(c, batch, [other], context: context);
          // Cascading deletion alone must not make this test pass: the
          // deleted account also cannot seek the surviving statement.
          await f.expectRead(deleted, batch, [], context: context);
        }
      },
    );
  }
}
