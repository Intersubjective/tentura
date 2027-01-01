@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import '../support/disposable_pg_target.dart';
import '../support/statement_visibility_fixture.dart';

/// Whoever looks at a profile reloads its statements on a `profile` hint for
/// the subject, so every change of the published set has to send one.
void main() {
  late StatementVisibilityFixture f;
  late StreamIterator<String> frames;
  var marker = 0;

  setUpAll(() async {
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_STATEMENT_REALTIME_TEST_DB',
        defaultNamePrefix: 'tentura_test_statement_realtime',
        useDevBindings: true,
      ),
      lastInclusiveVersion: '0428',
    );
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    f = StatementVisibilityFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    await migrateDbSchema(f.pg);
    await f.pg.execute('DROP EXTENSION IF EXISTS pgmer2 CASCADE');
    await f.pg.execute(
      'DROP FUNCTION IF EXISTS public.mr_mutual_scores(text, text)',
    );
  });

  setUp(() async {
    await f.reset();
    // A writes about B; C is a third person who looks at B's profile.
    await f.trust(a, b);
    await f.trust(b, c);
    frames = StreamIterator(f.pg.channels['entity_changes']);
    addTearDown(frames.cancel);
  });

  /// The hints about B's profile committed since the previous call.
  Future<List<Map<String, Object?>>> hints(Future<void> Function() act) async {
    // Subscribe before the write; the marker then fences what it sent.
    var next = frames.moveNext();
    await f.pg.execute('LISTEN entity_changes');
    await act();
    final end = 'marker-${++marker}';
    await f.pg.execute("SELECT pg_notify('entity_changes', '$end')");
    final result = <Map<String, Object?>>[];
    while (await next.timeout(const Duration(seconds: 5))) {
      if (frames.current == end) return result;
      if (!frames.current.startsWith('marker-')) {
        final hint = jsonDecode(frames.current) as Map<String, Object?>;
        if (hint['entity'] == 'profile' && hint['id'] == b) result.add(hint);
      }
      next = frames.moveNext();
    }
    fail('notification channel closed');
  }

  Matcher reachesViewer() => allOf(
    isNotEmpty,
    everyElement(
      allOf(
        // A and B may both have B's profile open, just like C.
        containsPair('user_ids', containsAll([a, b, c])),
        // A third viewer may not learn who caused the change.
        isNot(contains('actor_user_id')),
      ),
    ),
  );

  Future<StatementIds> submit() => f.store.create(
    authorId: a,
    subjectId: b,
    text: 'Repaired the archive.',
    submissionKey: 'first',
  );

  Future<void> approve(StatementIds ids) => f.store.decide(
    statementId: ids.statementId,
    revisionId: ids.revisionId,
    decision: 'approved',
  );

  Future<void> withdraw(StatementIds ids) async => expect(
    await f.store.withdraw(statementId: ids.statementId, actorId: a),
    isTrue,
  );

  Future<StatementIds> edit(StatementIds ids) => f.store.revise(
    authorId: a,
    statementId: ids.statementId,
    text: 'Catalogued the archive.',
    submissionKey: 'edit',
  );

  test('approval of a statement reaches a third viewer', () async {
    final ids = await submit();
    expect(await hints(() => approve(ids)), reachesViewer());
  });

  test('withdrawal of a published statement reaches a third viewer', () async {
    final ids = await submit();
    await approve(ids);
    expect(await hints(() => withdraw(ids)), reachesViewer());
  });

  test('only accepting the edit reaches a third viewer', () async {
    final ids = await submit();
    await approve(ids);
    late StatementIds changed;
    expect(await hints(() async => changed = await edit(ids)), isEmpty);
    expect(await hints(() => approve(changed)), reachesViewer());
  });

  test('withdrawal with a pending edit reaches a third viewer', () async {
    final ids = await submit();
    await approve(ids);
    final pending = await edit(ids);
    expect(await hints(() => withdraw(pending)), reachesViewer());
  });

  test('removal of an approval reaches a third viewer', () async {
    final ids = await submit();
    await approve(ids);
    expect(
      await hints(() => f.store.removeApproval(ids.revisionId)),
      reachesViewer(),
    );
  });

  test('what was never published sends nothing', () async {
    late StatementIds ids;
    expect(await hints(() async => ids = await submit()), isEmpty);
    expect(await hints(() async => ids = await edit(ids)), isEmpty);
    expect(
      await hints(
        () => f.store.decide(
          statementId: ids.statementId,
          revisionId: ids.revisionId,
          decision: 'declined',
        ),
      ),
      isEmpty,
    );
    expect(await hints(() => withdraw(ids)), isEmpty);
  });
}
