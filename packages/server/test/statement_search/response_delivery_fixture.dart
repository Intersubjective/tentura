import 'dart:convert';
// Like the authoring and feedback suites, bind a use-case command at run time.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:clock/clock.dart';
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/entity/inbox_item_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/port/statement_moderation_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/port/statement_review_delivery_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_channel_delivery_case.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';

import '../support/statement_visibility_fixture.dart';
import 'review_delivery_fixture.dart';

const responderName = 'BorislavHeron';
const unknownResponse = 'R0123456789ab';

/// What the author of a statement reads after opening a response.
typedef OpenedResponse = ({
  String revisionId,
  String text,
  StatementOutcome outcome,
  String note,
});

// The required calling contract, binding for the implementation in the same way
// as in the authoring (d04) and feedback (d07) suites. A test has to name what
// it calls, and nothing earlier can open a response with its wording:
//
//   StatementReviewCase.openResponse({
//     required String viewerId,
//     required String responseId,
//   })
//
// - responseId is the ID of the Activity receipt or of the reviewed revision.
// - The result has the getters revisionId, text (the reviewed wording), outcome
//   (a StatementOutcome) and note. Its class, and anything else it carries, is
//   free.
// - Every ID that opens nothing for this viewer throws the same
//   IdNotFoundException as an unknown one.
//
// It is resolved at run time, so a missing command is a failed expectation and
// not a compile error. Not part of the contract: the presentation key and event
// type of the item, its copy, and its field in InboxItemEntity.
//
// What is committed is read with SQL from the storage that decisions, reports
// and D06 delivery already use: statement_response, statement_decision,
// statement_report_copy, complaint, attention_channel_delivery and
// visible_attention_receipts(). A response has to go through those as well.

/// B's return notes as A finds them in Activity, on top of the delivery
/// fixture of pending reviews.
final class ResponseDelivery {
  ResponseDelivery(this.f);

  final ReviewDeliveryFixture f;

  Future<void> reset() async {
    await f.reset();
    await f.pg.execute(
      'TRUNCATE public.statement_report_copy, public.complaint CASCADE',
    );
    await f.pg.execute('''
UPDATE public."user" SET display_name = '$responderName' WHERE id = '$b'
''');
    f.devices.recipients = {a, b};
  }

  Future<void> decide(
    StatementReceipt r, {
    StatementOutcome outcome = StatementOutcome.approved,
    String? note = privateNote,
  }) => f.reviews.decide(
    subjectId: b,
    revisionId: r.revisionId,
    outcome: outcome,
    note: note,
  );

  /// B's note on somebody else's statement reaches that author. A test that
  /// expects silence for A runs it to know that delivery works at all.
  Future<void> expectDeliveryWorks() async {
    await f.trust(d, b);
    final other = await withClock(
      Clock.fixed(f.submitted),
      () => f.author.submit(
        authorId: d,
        subjectId: b,
        text: wording,
        submissionKey: 'other-author',
      ),
    );
    await decide(other);
    await items([other], account: d);
  }

  /// [account] has exactly one response per revision, in the inbox page, the
  /// feed and the counters. Returns their IDs in the order of [revisions].
  Future<List<String>> items(
    List<StatementReceipt> revisions, {
    String account = a,
    bool seen = false,
  }) async {
    final inbox = await InboxRepository(f.primary).fetchByUserId(account);
    expect(
      inbox,
      hasLength(revisions.length),
      reason: 'One inbox item per return note',
    );
    final attention = getIt<AttentionQueryPort>();
    final feed = await attention.attentionFeed(
      accountId: account,
      view: AttentionFeedView.all,
    );
    expect(feed.page.items, hasLength(revisions.length));
    final ids = <String>[];
    for (final r in revisions) {
      final receipt = feed.page.items.singleWhere(
        (i) => {
          i.targetEntityId,
          ...ReviewDeliveryFixture.linkIds(i.actionUrl),
        }.contains(r.revisionId),
        orElse: () => fail('No response addresses ${r.revisionId}'),
      );
      expect(receipt.accountId, account);
      expect(receipt.presentationKey, isNot(kStatementReviewPresentationKey));
      expect(receipt.seenAt, seen ? isNotNull : isNull);
      final item = inbox.singleWhere(
        (i) => '$i'.contains(r.revisionId) || '$i'.contains(receipt.id),
        orElse: () => fail('No inbox item addresses ${r.revisionId}'),
      );
      expect(item.userId, account);
      expect(item.reviewRevisionId, isNull, reason: 'Not a pending review');
      ids.add(receipt.id);
    }
    expect(ids.toSet(), hasLength(revisions.length));
    final unread = seen ? 0 : revisions.length;
    expect(feed.summary.unreadTotal, unread);
    final summary = await f.summary(account);
    expect(summary.historySummary.unreadTotal, unread);
    expect(summary.historySummary.needsYouTotal, 0);
    expect(summary.forYouDot, unread > 0);
    return ids;
  }

  /// Everything Activity shows [account], and the alerts queued for them.
  Future<
    ({
      List<InboxItemEntity> inbox,
      AttentionFeed feed,
      AttentionSurfaceSummary summary,
      List<ReviewJob> alerts,
    })
  >
  activity([String account = a]) async => (
    inbox: await InboxRepository(f.primary).fetchByUserId(account),
    feed: await getIt<AttentionQueryPort>().attentionFeed(
      accountId: account,
      view: AttentionFeedView.all,
    ),
    summary: await f.summary(account),
    alerts: await alerts(account),
  );

  /// No unread count and no dot are left for [account].
  Future<void> expectNothingUnread([String account = a]) async {
    final now = await activity(account);
    expect(now.feed.summary.unreadTotal, 0);
    expect(now.summary.historySummary.unreadTotal, 0);
    expect(now.summary.forYouDot, isFalse);
  }

  Future<String> item(StatementReceipt r, {bool seen = false}) async =>
      (await items([r], seen: seen)).single;

  /// The committed receipts, read outside the application so that the read
  /// cannot repair a missed event or worker run.
  Future<List<String>> stored([String account = a]) async => [
    for (final row in await f.pg.execute('''
SELECT receipt_id FROM public.visible_attention_receipts('$account')
ORDER BY receipt_id
'''))
      row.single! as String,
  ];

  Future<List<ReviewJob>> alerts([String account = a]) async => [
    for (final job in await f.jobs())
      if (job.recipient == account) job,
  ];

  /// Alerts a worker could still pick up.
  Future<int> unsentAlerts([String account = a]) async {
    final rows = await f.pg.execute('''
SELECT count(*)::int FROM public.attention_channel_delivery
WHERE account_id = '$account' AND status IN ('pending', 'leased')
''');
    return rows.single.single! as int;
  }

  Future<int> storedNotes() async {
    final rows = await f.pg.execute(
      'SELECT count(*)::int FROM public.statement_response',
    );
    return rows.single.single! as int;
  }

  /// When the only stored note reaches the end of its retention.
  Future<DateTime> retentionEnd() async {
    final rows = await f.pg.execute(
      'SELECT created_at FROM public.statement_response',
    );
    return (rows.single.single! as DateTime).toUtc().add(
      const Duration(days: 90),
    );
  }

  Future<void> deliver(DateTime now, {String worker = 'sender'}) => withClock(
    Clock.fixed(now),
    () => getIt<AttentionChannelDeliveryCase>().runDue(
      workerId: worker,
      now: now,
    ),
  );

  /// The retention, catch-up and push jobs of a freshly started worker whose
  /// own clock is at [now], unlike the worker of [ReviewDeliveryFixture.sweepAt].
  Future<void> workerPass(DateTime now) => withClock(
    Clock.fixed(now),
    () => TaskWorkerCase(
      getIt<ImageRepositoryPort>(),
      getIt<TaskRepositoryPort>(),
      getIt<EmailDigestCase>(),
      getIt<NotificationOutboxRepositoryPort>(),
      statementModeration: getIt<StatementModerationPort>(),
      statementReviewDelivery: getIt<StatementReviewDeliveryPort>(),
      attentionChannelDelivery: getIt<AttentionChannelDeliveryCase>(),
      env: f.session.target.databaseEnv,
      logger: Logger('ResponseRetention'),
      clock: () => now,
    ).tick(),
  );

  Future<OpenedResponse> open(String viewer, String id) async {
    final reviews = vm.reflect(f.reviews);
    expect(
      reviews.type.instanceMembers.containsKey(#openResponse),
      isTrue,
      reason: 'StatementReviewCase cannot open a response',
    );
    final command =
        reviews.getField(#openResponse).reflectee
            as Future<Object> Function({
              required String viewerId,
              required String responseId,
            });
    final response = vm.reflect(
      await command(viewerId: viewer, responseId: id),
    );
    T read<T>(Symbol name) => response.getField(name).reflectee as T;
    return (
      revisionId: read<String>(#revisionId),
      text: read<String>(#text),
      outcome: read<StatementOutcome>(#outcome),
      note: read<String>(#note),
    );
  }

  /// Every ID the author can hold opens the same response.
  Future<void> expectOpens(
    StatementReceipt r,
    Iterable<String> ids, {
    String text = wording,
    String note = privateNote,
    StatementOutcome outcome = StatementOutcome.approved,
  }) async {
    for (final id in {...ids, r.revisionId}) {
      expect(await open(a, id), (
        revisionId: r.revisionId,
        text: text,
        outcome: outcome,
        note: note,
      ));
    }
  }

  /// The client-visible refusal, with the ID the caller supplied masked.
  Future<String> refusal(String viewer, String id) async {
    try {
      await open(viewer, id);
    } on IdNotFoundException catch (error) {
      return jsonEncode(error.toMap).replaceAll(id, '<requested>');
    }
    fail('A stale or unauthorized ID opened a response');
  }

  /// Exactly [accounts] are told to refetch their Activity, one event each.
  Future<void> expectInvalidation(
    StatementReceipt r,
    Set<String> accounts,
  ) async {
    final told = <Object?>{};
    for (final event in await f.events()) {
      final raw = jsonEncode(event);
      for (final secret in [
        authorName,
        responderName,
        wording,
        privateNote,
        r.statementId,
        r.revisionId,
      ]) {
        expect(raw, isNot(contains(secret)));
      }
      // Votes and blocks have their own fan-out, with or without a response.
      if ({'relationship', 'constellation_field'}.contains(event['entity'])) {
        continue;
      }
      // A published statement refreshes its subject's profile, not Activity.
      // This includes the author, who now sees the approval on that profile.
      if (event['entity'] == 'profile') {
        expect(event['id'], r.subjectId);
        expect(event['user_ids'], contains(a));
        continue;
      }
      expect(event['entity'], 'notification');
      expect(event['user_ids'], [event['id']]);
      told.add(event['id']);
      if (event['id'] == a) expect(raw, isNot(contains(b)));
    }
    expect(told, accounts);
  }

  Future<void> setPreferences(
    String account, {
    required String locale,
    required bool lockScreenSafe,
  }) => f.pg.execute(
    Sql.named('''
INSERT INTO public.notification_preference (account_id, locale, lock_screen_safe)
VALUES (@account, @locale, @safe)
ON CONFLICT (account_id) DO UPDATE SET locale = EXCLUDED.locale,
  lock_screen_safe = EXCLUDED.lock_screen_safe
'''),
    parameters: {
      'account': account,
      'locale': locale,
      'safe': lockScreenSafe,
    },
  );
}
