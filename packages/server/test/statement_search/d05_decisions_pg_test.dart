@Tags(['pg', 'multi-connection', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/port/statement_moderation_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';

import '../support/deny_direct_grants.dart';
import '../support/disposable_pg_target.dart';
import '../support/log_capture.dart';
import '../support/pg_wait.dart';
import '../support/session_database_di_harness.dart';
import '../support/statement_visibility_fixture.dart';

const _words = 'Repaired the archive — C++ and SQL.';
const _edit = 'Catalogued the archive.';
const _self = 'I restore manuscripts.';
const _note = 'Thank you!  Спасибо за помощь.';
const _unknown = 'R0123456789ab';
const _request = (beaconId: 'Bshared000001', title: 'Restore the archive');
const _approved = StatementOutcome.approved;
const _declined = StatementOutcome.declined;
const _tick = Duration(microseconds: 1);
const _retention = Duration(days: 90);

final class _ReviewActions {
  late final _case = getIt<StatementReviewCase>();

  Future<List<VisibleStatementRevision>> listReviews(String subject) =>
      _case.listReviews(subjectId: subject);

  Future<VisibleStatementRevision> readReview(String subject, String id) =>
      _case.readReview(subjectId: subject, revisionId: id);

  Future<List<VisibleStatementRevision>> listProfile(
    String viewer,
    String subject,
  ) => _case.listProfile(viewerId: viewer, subjectId: subject);

  Future<VisibleStatementRevision> readProfile(String viewer, String id) =>
      _case.readProfile(viewerId: viewer, revisionId: id);

  Future<void> decide(
    String subject,
    String id,
    StatementOutcome outcome, [
    String? note,
  ]) => note == null
      ? _case.decide(subjectId: subject, revisionId: id, outcome: outcome)
      : _case.decide(
          subjectId: subject,
          revisionId: id,
          outcome: outcome,
          note: note,
        );

  Future<void> remove(String subject, String id) =>
      _case.remove(subjectId: subject, revisionId: id);

  Future<String?> readResponse(String viewer, String id) =>
      _case.readResponse(viewerId: viewer, revisionId: id);

  Future<void> report(String reporter, String id, {bool note = false}) => note
      ? _case.reportResponse(reporterId: reporter, revisionId: id)
      : _case.reportStatement(reporterId: reporter, revisionId: id);
}

// Compare every public field, not just the fields the current UI displays.
Map<String, Object?> _fields(Object item) {
  final instance = vm.reflect(item);
  return {
    for (final m in instance.type.instanceMembers.values)
      if (m.isGetter &&
          !m.isPrivate &&
          !const {#hashCode, #runtimeType}.contains(m.simpleName))
        vm.MirrorSystem.getName(m.simpleName):
            instance.getField(m.simpleName).reflectee as Object?,
  };
}

void _noContent(Object? value) {
  for (final text in [_words, _note]) {
    expect('$value', isNot(contains(text)));
  }
}

// A retry with different input collides with an already committed command.
// Accept the existing duplicate-ID error or a statement-specific conflict,
// not an unrelated validation, authorization, stale or rate-limit failure.
final _decisionConflict = anyOf(
  isA<IdDuplicateException>(),
  isA<ExceptionBase>().having(
    (error) => error.runtimeType.toString(),
    'domain conflict',
    'StatementDecisionConflictException',
  ),
);

Future<ExceptionBase> _rejection(
  Future<void> Function() action,
  Matcher expected,
) async {
  try {
    await action();
  } on ExceptionBase catch (error) {
    expect(error, expected);
    _noContent(error);
    return error;
  }
  fail('Expected a domain rejection');
}

Future<void> _notFound(Future<void> Function() action) async {
  final error = await _rejection(action, isA<IdNotFoundException>());
  expect(error.toMap, const IdNotFoundException().toMap);
}

void main() {
  late StatementVisibilityFixture f;
  late StatementAuthoringCase author;
  late StatementModerationPort moderation;
  late Set<String> storage;
  final api = _ReviewActions();
  final submitted = DateTime.timestamp().subtract(const Duration(seconds: 1));
  final editTime = submitted.add(const Duration(seconds: 1));

  Future<Set<String>> tables() async => {
    for (final row in await f.pg.execute(
      "SELECT tablename FROM pg_tables WHERE schemaname = 'public'",
    ))
      row.single! as String,
  };

  setUpAll(() async {
    // Capture new storage regardless of table names or migration renumbering.
    final authoring = migrationsForTesting.singleWhere(
      (m) => m.statements.any(
        (sql) => sql.contains('CREATE TABLE public.statement_change '),
      ),
    );
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_STATEMENT_REVIEW_TEST_DB',
        defaultNamePrefix: 'tentura_test_statement_review',
        useDevBindings: true,
      ),
      lastInclusiveVersion: authoring.version,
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
    final before = await tables();
    await migrateDbSchema(f.pg);
    storage = {
      'attributed_statement',
      ...before.where((name) => name.startsWith('statement_')),
      ...(await tables()).difference(before),
    };
    // Only reciprocal explicit votes here. The score path has its own MR suite.
    await f.pg.execute('DROP EXTENSION IF EXISTS pgmer2 CASCADE');
    await f.pg.execute(
      'DROP FUNCTION IF EXISTS public.mr_mutual_scores(text, text)',
    );
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    await configureSessionDatabaseTestGraph(session.target.databaseEnv);
    addTearDown(getIt<TenturaDb>().close);
    author = getIt<StatementAuthoringCase>();
    moderation = getIt<StatementModerationPort>();
  });

  Future<void> reset() async {
    await f.reset();
    // Report copies deliberately survive deletion of both people.
    await f.pg.execute(
      'TRUNCATE public.complaint, ${storage.map((t) => 'public."$t"').join(', ')} CASCADE',
    );
    for (final (left, right) in requiredPairs) {
      await f.trust(left, right);
    }
  }

  setUp(reset);

  Future<StatementReceipt> submit({String? requestId}) => withClock(
    Clock.fixed(submitted),
    () => author.submit(
      authorId: a,
      subjectId: b,
      text: _words,
      submissionKey: 'first',
      requestId: requestId,
    ),
  );

  Future<StatementReceipt> edit(StatementReceipt base) => withClock(
    Clock.fixed(editTime),
    () => author.edit(
      authorId: a,
      statementId: base.statementId,
      baseRevisionId: base.revisionId,
      text: _edit,
      submissionKey: 'edit',
    ),
  );

  Future<void> withdraw(StatementReceipt r) => author.withdraw(
    authorId: a,
    statementId: r.statementId,
  );

  Future<void> decide(
    String id, {
    StatementOutcome outcome = _approved,
    String? note,
    String actor = b,
  }) => api.decide(actor, id, outcome, note);

  Future<void> remove(String id, {String actor = b}) => api.remove(actor, id);

  Future<String?> response(String id, [String viewer = a]) =>
      api.readResponse(viewer, id);

  Future<List<VisibleStatementRevision>> profile([String viewer = c]) =>
      api.listProfile(viewer, b);

  Future<Map<String, List<String>>> snapshot() async => {
    for (final table in {...storage, 'complaint'})
      table: [
        for (final row in await f.pg.execute(
          'SELECT to_jsonb(t)::text FROM public."$table" t ORDER BY 1',
        ))
          row.single! as String,
      ],
  };

  Future<void> expectDecision(
    StatementReceipt r,
    StatementOutcome? outcome, {
    String? note,
    bool expired = false,
  }) async {
    final decisions = await f.pg.execute(
      'SELECT statement_id, revision_id, decision FROM public.statement_decision',
    );
    final notes = await f.pg.execute(
      'SELECT statement_id, revision_id, body FROM public.statement_response',
    );
    expect(decisions.map((row) => row.toList()), [
      if (outcome != null) [r.statementId, r.revisionId, outcome.name],
    ]);
    expect(notes.map((row) => row.toList()), [
      if (outcome != null && !expired) [r.statementId, r.revisionId, note],
    ]);
  }

  Future<void> discovery(String id, {required bool visible}) {
    final candidate = (authorId: a, subjectId: b, revisionId: id);
    return f.expectRead(c, [candidate], [if (visible) candidate]);
  }

  void expectItem(
    VisibleStatementRevision item,
    StatementReceipt r, {
    String writer = a,
    String text = _words,
    StatementOutcome? decision,
    bool linked = false,
  }) {
    expect(item.statementId, r.statementId);
    expect(item.revisionId, r.revisionId);
    expect(item.authorId, writer);
    expect(item.subjectId, b);
    expect(item.text, text);
    expect(item.decision, decision?.name);
    expect(item.requestId, linked ? _request.beaconId : null);
    expect(item.requestTitle, linked ? _request.title : null);
    final fields = '${_fields(item)}';
    expect(fields, isNot(contains(_note)));
    if (!linked) {
      expect(fields, isNot(contains(_request.title)));
      expect(fields, isNot(contains(_request.beaconId)));
    }
  }

  Future<void> reviewable(
    StatementReceipt r, {
    bool approved = false,
    bool linked = false,
    String text = _words,
  }) async {
    final list = await api.listReviews(b);
    final detail = await api.readReview(b, r.revisionId);
    expectItem(
      list.single,
      r,
      text: text,
      linked: linked,
      decision: approved ? _approved : null,
    );
    expect(_fields(detail), _fields(list.single));
  }

  Future<void> noReview(String id) async {
    expect(await api.listReviews(b), isEmpty);
    await _notFound(() => api.readReview(b, id));
  }

  Future<void> noProfile(String id, [String viewer = c]) async {
    expect(await profile(viewer), isEmpty);
    await _notFound(() => api.readProfile(viewer, id));
  }

  Future<void> published(
    StatementReceipt r, {
    bool linked = false,
    String text = _words,
  }) async {
    final item = (await profile()).single;
    expectItem(item, r, linked: linked, text: text, decision: _approved);
    final detail = await api.readProfile(c, r.revisionId);
    expect(_fields(detail), _fields(item));
    await discovery(r.revisionId, visible: true);
  }

  Future<StatementReceipt> linkedSubmission() async {
    await f.pg.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('${_request.beaconId}', '$d', '${_request.title}', '',
        ${BeaconKind.request.value}, ${BeaconStatus.open.smallintValue}, false, now())
''');
    for (final person in [a, b]) {
      await f.pg.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('${_request.beaconId}', '$person', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted})
''');
    }
    return submit(requestId: _request.beaconId);
  }

  Future<void> forwardTo(String reader) => f.pg.execute('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('${_request.beaconId}', '$d', '$reader')
''');

  group('subject review', () {
    test('the exact revision stays manageable after approval; each reader '
        'must still be allowed to open the Request', () async {
      final r = await linkedSubmission();
      await reviewable(r, linked: true);
      await f.block(d, b);
      await reviewable(r);
      await f.unblock(d, b);
      await decide(r.revisionId);
      await reviewable(r, approved: true, linked: true);
      await published(r);
      await forwardTo(c);
      await published(r, linked: true);
      await f.block(d, c);
      await published(r);
      await reviewable(r, approved: true, linked: true);
    });

    test(
      'hard deletion clears the Request link without preventing approval',
      () async {
        final r = await linkedSubmission();
        await reviewable(r, linked: true);
        await f.pg.execute(
          "DELETE FROM public.beacon WHERE id = '${_request.beaconId}'",
        );
        await reviewable(r);
        await decide(r.revisionId);
        await published(r);
      },
    );

    test('lost participation prevents approval even with read access, '
        'but permits declining the revision', () async {
      final r = await linkedSubmission();
      await reviewable(r, linked: true);
      await f.pg.execute('''
UPDATE public.beacon_participant SET room_access = ${RoomAccessBits.none}
WHERE beacon_id = '${_request.beaconId}' AND user_id = '$b'
''');
      await f.block(d, b);
      final hidden = await f.pg.execute(
        "SELECT public.beacon_can_read_content('${_request.beaconId}', '$b')",
      );
      expect(hidden.single.single, isFalse);
      await reviewable(r);
      await f.unblock(d, b);
      // Losing participation invalidates the association. Give B independent
      // read access before deciding: read access alone cannot authorize it.
      await forwardTo(b);
      final read = await f.pg.execute(
        "SELECT public.beacon_can_read_content('${_request.beaconId}', '$b')",
      );
      expect(read.single.single, isTrue);
      expect(await f.store.sharedRequests(authorId: a, subjectId: b), isEmpty);
      final before = await snapshot();
      final invalidLink = await _rejection(
        () => f.store.validateRequest(
          authorId: a,
          subjectId: b,
          requestId: _request.beaconId,
        ),
        isA<IdWrongException>(),
      );
      final denied = await _rejection(
        () => decide(r.revisionId, note: _note),
        isA<IdWrongException>(),
      );
      expect(denied.toMap, invalidLink.toMap);
      expect(await snapshot(), before);
      await expectDecision(r, null);
      await decide(r.revisionId, outcome: _declined, note: _note);
      await expectDecision(r, _declined, note: _note);
      await noReview(r.revisionId);
      await noProfile(r.revisionId);
    });

    for (final outcome in StatementOutcome.values) {
      for (final (label, note) in [
        ('omitted', null),
        ('empty', ''),
        ('whitespace-only', ' \t\n '),
      ]) {
        test('${outcome.name} with note $label needs no shared Request '
            'and sends a decision without a note', () async {
          final r = await submit();
          final id = r.revisionId;
          expect(
            await f.store.sharedRequests(authorId: a, subjectId: b),
            isEmpty,
          );
          await reviewable(r);
          await noProfile(id);
          await noProfile(id, a);
          expect(await response(id), isNull);
          if (note == null) {
            await api.decide(b, id, outcome);
          } else {
            await decide(id, outcome: outcome, note: note);
          }
          await expectDecision(r, outcome);
          if (outcome == _approved) {
            expect((await profile(a)).single.revisionId, id);
          } else {
            await noProfile(id, a);
          }
          final saved = await snapshot();
          await decide(id, outcome: outcome, note: note);
          await _rejection(
            () => decide(id, outcome: outcome, note: _note),
            _decisionConflict,
          );
          expect(await snapshot(), saved);
          expect(await response(id), isNull);
          if (outcome == _approved) {
            await reviewable(r, approved: true);
            await published(r);
          } else {
            await noReview(id);
            await noProfile(id);
            await discovery(id, visible: false);
          }
        });
      }

      test('${outcome.name} delivers the exact note only to the visible '
          'author, never in management or profile results', () async {
        final r = await submit();
        final id = r.revisionId;
        expect(await response(id), isNull);
        await decide(id, outcome: outcome, note: _note);
        await expectDecision(r, outcome, note: _note);
        expect(await response(id), _note);
        for (final viewer in [b, c]) {
          expect(await response(id, viewer), isNull);
        }
        final own = (await author.listOwn(authorId: a)).single;
        expect('${_fields(own)}', isNot(contains(_note)));
        if (outcome == _approved) {
          await reviewable(r, approved: true);
          await published(r);
        } else {
          await noReview(id);
          await noProfile(id);
        }
        await f.disconnect(a, b);
        expect(await response(id), isNull);
        await f.trust(a, b);
        expect(await response(id), _note);
        for (final (from, to) in [(a, b), (b, a)]) {
          await f.block(from, to);
          expect(await response(id), isNull);
          await f.unblock(from, to);
          expect(await response(id), _note);
        }
      });

      test('${outcome.name} retries preserve the first decision and note, '
          'rejecting a different decision or message', () async {
        final r = await submit();
        final id = r.revisionId;
        await decide(id, outcome: outcome, note: _note);
        await expectDecision(r, outcome, note: _note);
        final saved = await snapshot();
        await decide(id, outcome: outcome, note: _note);
        expect(await snapshot(), saved);
        for (final (other, note) in [
          (outcome == _approved ? _declined : _approved, _note),
          (outcome, 'Different note'),
          (outcome, null),
        ]) {
          await _rejection(
            () => decide(id, outcome: other, note: note),
            _decisionConflict,
          );
          expect(await snapshot(), saved);
          expect(await response(id), _note);
        }
      });

      test('a refused note insert rolls back the ${outcome.name} decision '
          'and permits a clean retry', () async {
        final r = await submit();
        final before = await snapshot();
        // Unlike a table write, nextval survives rollback. Verify that we
        // reached the insert, not that any particular SQL error escaped.
        await f.pg.execute('CREATE SEQUENCE public.note_attempt');
        try {
          await f.pg.execute(r'''
CREATE FUNCTION public.refuse_response() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM nextval('public.note_attempt');
  RAISE EXCEPTION 'test rejected note';
END $$
''');
          await f.pg.execute('''
CREATE TRIGGER refuse_response BEFORE INSERT ON public.statement_response
FOR EACH ROW EXECUTE FUNCTION public.refuse_response()
''');
          try {
            await decide(r.revisionId, outcome: outcome, note: _note);
            fail('The decision reported success after the note failed');
          } on TestFailure {
            rethrow;
          } on Exception catch (error) {
            _noContent(error);
          }
          final attempts = await f.pg.execute(
            'SELECT is_called FROM public.note_attempt',
          );
          expect(attempts.single.single, isTrue);
        } finally {
          await f.pg.execute(
            'DROP FUNCTION IF EXISTS public.refuse_response() CASCADE',
          );
          await f.pg.execute('DROP SEQUENCE public.note_attempt');
        }
        expect(await snapshot(), before);
        await expectDecision(r, null);
        await reviewable(r);
        await noProfile(r.revisionId);
        await decide(r.revisionId, outcome: outcome, note: _note);
        await expectDecision(r, outcome, note: _note);
      });
    }

    for (final state in ['superseded', 'withdrawn', 'expired', 'unknown']) {
      test(
        '$state revisions reject decisions without leaving a response',
        () async {
          final r = await submit();
          final id = state == 'unknown' ? _unknown : r.revisionId;
          final expires = submitted.add(const Duration(days: 30));
          switch (state) {
            case 'superseded':
              final newer = await edit(r);
              await reviewable(newer, text: _edit);
            case 'withdrawn':
              await withdraw(r);
            case 'expired':
              await withClock(
                Clock.fixed(expires.subtract(_tick)),
                () => reviewable(r),
              );
          }
          await withClock(
            Clock.fixed(state == 'expired' ? expires : editTime),
            () async {
              final before = await snapshot();
              await _notFound(
                () => api.readReview(b, id),
              );
              if (state == 'withdrawn' || state == 'expired') {
                await noReview(id);
              }
              for (final outcome in StatementOutcome.values) {
                Future<void> attempt() =>
                    decide(id, outcome: outcome, note: _note);
                if (state == 'superseded') {
                  await _rejection(
                    attempt,
                    isA<StatementRevisionStaleException>(),
                  );
                  await f.block(b, a);
                  await _notFound(attempt);
                  await f.unblock(b, a);
                } else {
                  await _notFound(attempt);
                }
                expect(await snapshot(), before);
              }
              await expectDecision(r, null);
              await noProfile(id);
            },
          );
        },
      );
    }
  });

  group('authorization before revealing a revision', () {
    Future<void> denied(String actor, String id) async {
      final before = await snapshot();
      for (final action in <Future<void> Function(String)>[
        (key) => api.readReview(actor, key),
        for (final outcome in StatementOutcome.values)
          (key) => decide(key, actor: actor, outcome: outcome, note: _note),
        (key) => remove(key, actor: actor),
      ]) {
        final missing = await _rejection(
          () => action(_unknown),
          isA<IdNotFoundException>(),
        );
        final actual = await _rejection(
          () => action(id),
          isA<IdNotFoundException>(),
        );
        expect(actual.toMap, missing.toMap);
        expect(actual.toMap, const IdNotFoundException().toMap);
      }
      expect(await api.listReviews(actor), isEmpty);
      expect(await snapshot(), before);
    }

    for (final actor in [a, c]) {
      test('${label(actor)} cannot review, decide or remove another person’s '
          'pending or approved statement', () async {
        final r = await submit();
        await denied(actor, r.revisionId);
        await reviewable(r);
        await decide(r.revisionId);
        await denied(actor, r.revisionId);
        await published(r);
      });
    }

    for (final (reason, lose, restore) in [
      ('lost visibility', () => f.disconnect(a, b), () => f.trust(a, b)),
      ('author block', () => f.block(a, b), () => f.unblock(a, b)),
      ('subject block', () => f.block(b, a), () => f.unblock(b, a)),
    ]) {
      test(
        '$reason hides both pending and approved reviews until restored',
        () async {
          final r = await submit();
          await reviewable(r);
          await lose();
          await denied(b, r.revisionId);
          await restore();
          await reviewable(r);
          await decide(r.revisionId);
          await lose();
          await denied(b, r.revisionId);
          await noProfile(r.revisionId);
          await restore();
          await reviewable(r, approved: true);
          await published(r);
        },
      );
    }
  });

  test('subject removal is not a substitute for declining a pending review '
      'or withdrawing a self-description', () async {
    final pending = await submit();
    final self = await author.publish(
      authorId: b,
      subjectId: b,
      text: _self,
      submissionKey: 'self',
    );
    final before = await snapshot();
    await _notFound(() => remove(pending.revisionId));
    await _notFound(() => remove(self.revisionId));
    expect(await snapshot(), before);
    await reviewable(pending);
    expectItem(
      (await profile()).single,
      self,
      writer: b,
      text: _self,
      decision: _approved,
    );
  });

  test('removal immediately revokes management, profile and discovery; '
      're-editing does not restore publication', () async {
    final r = await submit();
    final id = r.revisionId;
    await decide(id, note: _note);
    await published(r);
    await remove(id);
    await noProfile(id);
    await discovery(id, visible: false);
    await noReview(id);
    final removed = await snapshot();
    await remove(id);
    expect(await snapshot(), removed);
    await _notFound(() => decide(id, note: _note));
    expect(await snapshot(), removed);
    final replacement = await edit(r);
    await noProfile(replacement.revisionId);
    await _notFound(() => api.readReview(b, id));
    await _notFound(() => api.readProfile(c, id));
    await discovery(id, visible: false);
  });

  test('profile count and detail include only current eligible attributions '
      'and self-descriptions across each visibility pair', () async {
    final r = await submit();
    final self = await author.publish(
      authorId: b,
      subjectId: b,
      text: _self,
      submissionKey: 'self',
    );
    Future<void> check({required bool showAuthor, bool showSelf = true}) async {
      final list = await profile();
      expect(
        list.map((item) => item.revisionId),
        unorderedEquals([
          if (showAuthor) r.revisionId,
          if (showSelf) self.revisionId,
        ]),
      );
      for (final (receipt, allowed, writer, text) in [
        (r, showAuthor, a, _words),
        (self, showSelf, b, _self),
      ]) {
        final id = receipt.revisionId;
        Future<VisibleStatementRevision> detail() => api.readProfile(c, id);
        if (!allowed) {
          await _notFound(detail);
          continue;
        }
        final item = list.singleWhere((row) => row.revisionId == id);
        expectItem(
          item,
          receipt,
          writer: writer,
          text: text,
          decision: _approved,
        );
        expect(_fields(await detail()), _fields(item));
      }
    }

    await check(showAuthor: false);
    await decide(r.revisionId, note: _note);
    await check(showAuthor: true);
    await _notFound(() => api.readProfile(c, _unknown));
    for (final (left, right) in requiredPairs) {
      final showSelf = (left, right) != (c, b);
      await f.disconnect(left, right);
      await check(showAuthor: false, showSelf: showSelf);
      await f.trust(left, right);
      await check(showAuthor: true);
      for (final (from, to) in [(left, right), (right, left)]) {
        await f.block(from, to);
        await check(showAuthor: false, showSelf: showSelf);
        await f.unblock(from, to);
        await check(showAuthor: true);
      }
    }
    final ownView = await profile(a);
    expect(ownView, hasLength(2));
    expectItem(
      ownView.singleWhere((row) => row.revisionId == self.revisionId),
      self,
      writer: b,
      text: _self,
      decision: _approved,
    );
    expectItem(await api.readProfile(a, r.revisionId), r, decision: _approved);
    await withdraw(r);
    await check(showAuthor: false);
  });

  group('transactions on separate PostgreSQL connections', () {
    // Hold the first command just short of commit. The second must actually
    // reach PostgreSQL before release. Observe only this database and this
    // blocker; a lock in an unrelated test cannot satisfy the barrier.
    Future<ExceptionBase?> overlap(
      String actor,
      Future<void> Function() first,
      Future<void> Function() second, {
      Future<void> Function()? whileWaiting,
    }) async {
      final entered = Completer<int>();
      final release = Completer<void>();
      final leader = getIt<MutatingUnitOfWorkPort>().run<void>(
        actorUserId: actor,
        action: () async {
          final pid = await getIt<TenturaDb>()
              .customSelect('SELECT pg_backend_pid() AS pid')
              .getSingle();
          await first();
          entered.complete(pid.read<int>('pid'));
          await release.future;
        },
      );
      Future<ExceptionBase?> follower() async {
        try {
          await second();
          return null;
        } on ExceptionBase catch (error) {
          return error;
        }
      }

      late Future<ExceptionBase?> result;
      try {
        final pid = await Future.any<int>([
          entered.future,
          leader.then<int>((_) => fail('The first transaction ended early')),
        ]).timeout(kStableStateWait);
        var finished = false;
        result = follower().whenComplete(() => finished = true);
        final wait = Stopwatch()..start();
        while (true) {
          final blocked = await f.pg.execute('''
SELECT EXISTS (SELECT 1 FROM pg_stat_activity
  WHERE datname = current_database() AND $pid = ANY(pg_blocking_pids(pid)))
''');
          if (blocked.single.single! as bool) {
            await whileWaiting?.call();
            break;
          }
          if (finished) {
            fail(
              'The second action completed before the first committed: ${await result}',
            );
          }
          if (wait.elapsed > kStableStateWait) {
            fail('The second connection did not reach the contested write');
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      } finally {
        release.complete();
        await leader.timeout(kCompletionWait);
      }
      return result.timeout(kCompletionWait);
    }

    for (final account in [a, b]) {
      test(
        'edit waits for account $account before locking its statement',
        () async {
          final r = await submit();
          final result = await overlap(
            account,
            () async {
              await getIt<TenturaDb>()
                  .customSelect(
                    "SELECT id FROM public.\"user\" WHERE id = '$account' FOR UPDATE",
                  )
                  .getSingle();
            },
            () async {
              await edit(r);
            },
            whileWaiting: () async {
              // Erasure must still be able to cascade to the statement.
              await f.pg.execute(
                "SELECT id FROM public.attributed_statement WHERE id = '${r.statementId}' FOR UPDATE NOWAIT",
              );
            },
          );
          expect(result, isNull);
        },
      );
    }

    for (final first in StatementOutcome.values) {
      final opposite = first == _approved ? _declined : _approved;
      for (final (retry, outcome, note) in [
        ('an identical decision and note', first, _note),
        ('the opposite decision', opposite, _note),
        ('a different note', first, 'A different message.'),
      ]) {
        final identical = first == outcome && note == _note;
        test(
          'a concurrent retry with $retry ${identical ? 'succeeds' : 'is rejected'} '
          'and preserves the single ${first.name} decision and note',
          () async {
            final r = await submit();
            final id = r.revisionId;
            final error = await overlap(
              b,
              () => decide(id, outcome: first, note: _note),
              () => decide(id, outcome: outcome, note: note),
            );
            if (identical) {
              expect(error, isNull);
            } else {
              expect(error, _decisionConflict);
              _noContent(error);
              expect('$error', isNot(contains(note)));
            }
            await expectDecision(r, first, note: _note);
            expect(await response(id), _note);
            if (first == _approved) {
              await published(r);
            } else {
              await noProfile(id);
              await discovery(id, visible: false);
            }
          },
        );
      }
    }

    for (final (change, actor) in [
      ('edit', a),
      ('withdrawal', a),
      ('author block', a),
      ('subject block', b),
    ]) {
      for (final approvalFirst in [false, true]) {
        test('$change commits ${approvalFirst ? 'after' : 'before'} approval '
            'without publishing stale words', () async {
          final r = await submit();
          final id = r.revisionId;
          await reviewable(r);
          Future<void> approve() => decide(id, note: _note);
          Future<void> compete() async {
            switch (change) {
              case 'edit':
                await edit(r);
              case 'withdrawal':
                await withdraw(r);
              default:
                // Join the contested transaction. f.block uses the separate
                // observer connection, so it would commit outside the barrier.
                const directBlockOnly = 0;
                await getIt<UserBlockRepositoryPort>().block(
                  blockerId: actor,
                  blockedId: actor == a ? b : a,
                  cascadeMode: directBlockOnly,
                );
            }
          }

          if (approvalFirst) {
            final result = await overlap(b, approve, compete);
            if (change == 'edit') {
              expect(result, isNull);
              final current = (await f.store.readCurrent(r.statementId))!;
              expect(current.text, _edit);
              expect(current.decision, isNull);
              await expectDecision(r, _approved, note: _note);
              await published(r);
              return;
            }
            expect(result, isNull);
            await expectDecision(r, _approved, note: _note);
          } else {
            final error = await overlap(actor, compete, approve);
            expect(
              error,
              change == 'edit'
                  ? isA<StatementRevisionStaleException>()
                  : isA<IdNotFoundException>(),
            );
            _noContent(error);
            await expectDecision(r, null);
          }
          final current = (await f.store.readCurrent(r.statementId))!;
          switch (change) {
            case 'edit':
              expect(current.text, _edit);
              expect(current.revisionId, isNot(id));
              expect(current.decision, isNull);
              await discovery(current.revisionId, visible: false);
            case 'withdrawal':
              expect(current.withdrawnAt, isNotNull);
            default:
              expect(
                await getIt<UserBlockRepositoryPort>().isBlockedPair(
                  a: a,
                  b: b,
                ),
                isTrue,
              );
          }
          await discovery(id, visible: false);
          await noProfile(id);
        });
      }
    }
  });

  group('what an author can learn', () {
    // Use the same people, keys, timestamps and wording. Replace only IDs
    // generated by these commands; keep all other public fields and errors.
    Future<List<Object?>> observations(
      String state, {
      required bool revise,
    }) async {
      await reset();
      final r = await submit();
      final id = r.revisionId;
      if (state != 'pending') {
        await decide(id, outcome: state == 'declined' ? _declined : _approved);
        if (state == 'removed') await remove(id);
      }
      // Only a live approval also appears on the shared profile.
      final list = await author.listOwn(authorId: a);
      expect(list.single.text, _words);
      expect(list.single.revisionId, id);
      if (state == 'approved') {
        expectItem((await profile(a)).single, r, decision: _approved);
        expectItem(await api.readProfile(a, id), r, decision: _approved);
      } else {
        await noProfile(id, a);
      }
      final ids = {r.statementId: '<statement>', id: '<revision>'};
      String normalize(Object? value) {
        var text = '$value';
        for (final entry in ids.entries) {
          text = text.replaceAll(entry.key, entry.value);
        }
        return text;
      }

      Map<String, String> shown(Object value) => _fields(value).map(
        (key, field) => MapEntry(key, normalize(field)),
      );
      Future<List<Object?>> own() async =>
          (await author.listOwn(authorId: a)).map(shown).toList();
      final retry = await author.submit(
        authorId: a,
        subjectId: b,
        text: _words,
        submissionKey: 'first',
      );
      expect(_fields(retry), _fields(r));
      expect(
        _fields((await author.listOwn(authorId: a)).single),
        _fields(list.single),
      );
      final note = await response(id);
      expect(note, isNull);
      expect(list.single.decision?.name, switch (state) {
        'pending' => null,
        'removed' => 'approved',
        _ => state,
      });
      final observed = <Object?>[
        shown(r),
        shown(retry),
        shown(list.single)..remove('decision'),
        note,
      ];
      if (revise) {
        final edited = await edit(r);
        expect(edited.statementId, r.statementId);
        expect(edited.revisionId, isNot(id));
        ids[edited.revisionId] = '<edited>';
        final updated = await own();
        expect(updated, hasLength(1));
        observed.addAll([shown(edited), updated]);
        final stale = await _rejection(
          () => author.edit(
            authorId: a,
            statementId: r.statementId,
            baseRevisionId: id,
            text: _words,
            submissionKey: 'stale',
          ),
          isA<StatementRevisionStaleException>(),
        );
        observed.add(normalize(stale));
      }
      await withdraw(r);
      await withdraw(r);
      final remaining = await own();
      expect(remaining, isEmpty);
      final gone = await _rejection(
        () => author.edit(
          authorId: a,
          statementId: r.statementId,
          baseRevisionId: id,
          text: _edit,
          submissionKey: 'after-withdrawal',
        ),
        isA<IdNotFoundException>(),
      );
      observed.addAll([remaining, normalize(gone)]);
      return observed;
    }

    for (final revise in [false, true]) {
      test(
        'own list, retry, ${revise ? 'edit, ' : ''}withdrawal and errors '
        'retain legacy receipt fields apart from the new decision',
        () async {
          final pending = await observations('pending', revise: revise);
          for (final state in [
            'declined',
            if (!revise) ...['approved', 'removed'],
          ]) {
            expect(
              await observations(state, revise: revise),
              pending,
              reason: state,
            );
          }
        },
      );
    }
  });

  group('restricted reports', () {
    final report = api.report;

    Future<void> refused(
      String reporter,
      String id, {
      bool note = false,
    }) async {
      final before = await snapshot();
      await _notFound(() => report(reporter, id, note: note));
      expect(await snapshot(), before);
    }

    // A single snapshot per source and kind, addressed by the ID the
    // complaint destination receives. No privileged lookup by revision ID.
    Future<Map<String, StatementEvidence>> evidence(
      String revisionId,
      Map<String, Set<String>> reporters,
    ) async {
      final rows = await f.pg.execute('''
SELECT id, kind, created_at FROM public.statement_report_copy
''');
      expect(rows.map((r) => r[1]), unorderedEquals(reporters.keys));
      final copies = <String, StatementEvidence>{};
      final expected = <(String, String)>[];
      for (final row in rows) {
        final id = row[0]! as String;
        final kind = row[1]! as String;
        final copy = (await moderation.readCopy(id))!;
        expect(copy.kind, kind);
        expect(copy.revisionId, revisionId);
        expect(copy.text, kind == 'response' ? _note : _words);
        expect(copy.createdAt.toUtc(), (row[2]! as DateTime).toUtc());
        copies[id] = copy;
        for (final reporter in reporters[kind]!) {
          expected.add((id, reporter));
        }
      }
      final complaints = await f.pg.execute('''
SELECT id, user_id, details, to_jsonb(t)::text FROM public.complaint t
''');
      expect(complaints.map((r) => (r[0], r[1])), unorderedEquals(expected));
      for (final row in complaints) {
        final copyId = row[0]! as String;
        final copy = copies[copyId]!;
        expect(row[2], allOf(contains(copyId), contains(copy.kind)));
        _noContent(row[3]);
      }
      return copies;
    }

    // Use a fresh worker at each boundary so its six-hour scheduling interval
    // cannot mask an off-by-one error in the production retention job.
    Future<void> tick(DateTime now) => TaskWorkerCase(
      getIt<ImageRepositoryPort>(),
      getIt<TaskRepositoryPort>(),
      getIt<EmailDigestCase>(),
      getIt<NotificationOutboxRepositoryPort>(),
      statementModeration: moderation,
      env: f.session.target.databaseEnv,
      logger: Logger('StatementRetention'),
      clock: () => now,
    ).tick();

    test('a subject can report a pending statement; other readers share '
        'the first copy after approval, with one complaint each', () async {
      final r = await submit();
      final id = r.revisionId;
      await refused(c, id);
      await report(b, id);
      final first = await evidence(id, {
        'statement': {b},
      });
      final saved = await snapshot();
      await report(b, id);
      expect(await snapshot(), saved);
      await decide(id, note: _note);
      await report(c, id);
      await report(a, id);
      await report(a, id, note: true);
      final all = await evidence(id, {
        'statement': {a, b, c},
        'response': {a},
      });
      final copyId = first.keys.single;
      expect(_fields(all[copyId]!), _fields(first[copyId]!));
      final reported = await snapshot();
      await report(c, id);
      await report(a, id, note: true);
      expect(await snapshot(), reported);
      await reviewable(r, approved: true);
      await published(r);
      for (final actor in [b, c]) {
        expect(await response(id, actor), isNull);
        await refused(actor, id, note: true);
      }
      // Reporting is not a new read grant. B still manages the approval,
      // C sees its public wording, and only A can open the return note.
      expect(await response(id), _note);
      for (final actor in [a, c]) {
        await _notFound(() => api.readReview(actor, id));
      }
      for (final actor in [a, b]) {
        expectItem(await api.readProfile(actor, id), r, decision: _approved);
      }
      await remove(id);
      await noReview(id);
      await noProfile(id);
      for (final actor in [a, b, c]) {
        await _notFound(() => api.readReview(actor, id));
        await _notFound(() => api.readProfile(actor, id));
        if (actor != a) expect(await response(id, actor), isNull);
      }
      // Separately, even knowing an evidence ID must not let an ordinary
      // reader retrieve a restricted copy after its source is removed.
      for (final entry in all.entries) {
        final evidenceId = entry.key;
        expect(
          _fields((await moderation.readCopy(evidenceId))!),
          _fields(entry.value),
        );
        for (final actor in [a, b, c]) {
          expect(await response(evidenceId, actor), isNull);
          await _notFound(() => api.readReview(actor, evidenceId));
          await _notFound(() => api.readProfile(actor, evidenceId));
        }
      }
    });

    test('unknown, missing and inaccessible content cannot generate copies '
        'or complaints, even on a previously authorized retry', () async {
      final r = await submit();
      final id = r.revisionId;
      await refused(a, _unknown, note: true);
      await refused(c, _unknown);
      await refused(a, id, note: true);
      await refused(c, id);
      await decide(id, outcome: _declined, note: _note);
      await refused(b, id);
      await refused(c, id);
      await refused(b, id, note: true);
      await refused(c, id, note: true);
      await f.disconnect(a, b);
      await refused(a, id, note: true);
      await f.trust(a, b);
      for (final (from, to) in [(a, b), (b, a)]) {
        await f.block(from, to);
        await refused(a, id, note: true);
        await f.unblock(from, to);
      }
      expect(await response(id), _note);
      await report(a, id, note: true);
      await evidence(id, {
        'response': {a},
      });
      await f.block(b, a);
      await refused(a, id, note: true);
    });

    test(
      'a viewer can no longer report an approval after a block or removal',
      () async {
        final r = await submit();
        final id = r.revisionId;
        await decide(id);
        for (final (left, right) in requiredPairs) {
          await f.block(left, right);
          await refused(c, id);
          await f.unblock(left, right);
        }
        await report(c, id);
        await evidence(id, {
          'statement': {c},
        });
        await remove(id);
        await refused(c, id);
        await refused(b, id);
      },
    );

    test('both snapshots outlive source deletion and expire exactly 90 days '
        'from the original report, not a repeat', () async {
      final r = await submit();
      final id = r.revisionId;
      await decide(id, note: _note);
      await report(c, id);
      await report(a, id, note: true);
      final copies = await evidence(id, {
        'statement': {c},
        'response': {a},
      });
      final before = await snapshot();
      await report(c, id);
      await report(a, id, note: true);
      expect(await snapshot(), before);
      await remove(id);
      await f.pg.execute(
        "DELETE FROM public.attributed_statement WHERE id = '${r.statementId}'",
      );
      expect(await f.store.readRevision(id), isNull);
      for (final actor in [a, b, c]) {
        expect(await response(id, actor), isNull);
        await _notFound(() => api.readReview(actor, id));
        await _notFound(() => api.readProfile(actor, id));
      }
      await expectDecision(r, null);
      final cutoffs =
          copies.values
              .map((e) => e.createdAt.toUtc().add(_retention))
              .toSet()
              .toList()
            ..sort();
      for (final cutoff in cutoffs) {
        for (final now in [cutoff.subtract(_tick), cutoff]) {
          await tick(now);
          for (final entry in copies.entries) {
            final saved = entry.value;
            final kept = await moderation.readCopy(entry.key);
            if (now.isBefore(saved.createdAt.toUtc().add(_retention))) {
              expect(_fields(kept!), _fields(saved));
            } else {
              expect(kept, isNull);
            }
          }
        }
      }
      expect((await snapshot())['statement_report_copy'], isEmpty);
    });

    test('the worker expires a reported note copy 90 days after its first '
        'save without revoking the approval', () async {
      final r = await submit();
      final id = r.revisionId;
      await decide(id, note: _note);
      await expectDecision(r, _approved, note: _note);
      expect(await response(id), _note);
      await report(a, id, note: true);
      final copies = await evidence(id, {
        'response': {a},
      });
      final copyId = copies.keys.single;
      final saved = copies.values.single;
      final cutoff = saved.createdAt.toUtc().add(_retention);
      await report(a, id, note: true);
      await tick(cutoff.subtract(_tick));
      expect(_fields((await moderation.readCopy(copyId))!), _fields(saved));
      await tick(cutoff);
      expect(await moderation.readCopy(copyId), isNull);
      expect((await snapshot())['statement_report_copy'], isEmpty);
      // The source note's own retention (policy.json: returnNoteRetention)
      // has elapsed by this point too; the decision remains discoverable.
      await expectDecision(r, _approved, expired: true);
      expect(await response(id), isNull);
      await refused(a, id, note: true);
      await published(r);
    });

    test('review and report storage denies direct grants and Hasura access; '
        'server logs contain neither wording nor response', () async {
      expect(
        storage,
        containsAll([
          'statement_decision',
          'statement_response',
          'statement_report_copy',
        ]),
      );
      // This shared guard checks every source in hasura/metadata.json for
      // tracked public tables as well as probing PostgreSQL ACLs and DML.
      await expectNoDirectGrants(f.pg, storage.toList());

      final records = <LogRecord>[];
      final level = Logger.root.level;
      Logger.root.level = Level.ALL;
      final subscription = Logger.root.onRecord.listen(records.add);
      addTearDown(() async {
        Logger.root.level = level;
        await subscription.cancel();
      });
      final r = await submit();
      final id = r.revisionId;
      await decide(id, note: _note);
      await reviewable(r, approved: true);
      await published(r);
      await report(c, id);
      await report(a, id, note: true);
      await evidence(id, {
        'statement': {c},
        'response': {a},
      });
      await refused(c, id, note: true);
      await remove(id);
      for (final record in records) {
        _noContent(logRecordText(record));
      }
    });
  });
}
