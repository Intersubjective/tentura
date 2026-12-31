import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart' show Fake;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/service/beacon_notification_service.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/fcm_message_entity.dart';
import 'package:tentura_server/domain/entity/fcm_token_entity.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/notification/notification_copy_renderer.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';
import 'package:tentura_server/domain/port/beacon_notification_port.dart';
import 'package:tentura_server/domain/port/email_notification_port.dart';
import 'package:tentura_server/domain/port/fcm_batch_queue_port.dart';
import 'package:tentura_server/domain/port/fcm_remote_repository_port.dart';
import 'package:tentura_server/domain/port/fcm_token_repository_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';

import '../support/disposable_pg_target.dart';
import '../support/pg_notification_recorder.dart';
import '../support/session_database_di_harness.dart';
import '../support/statement_visibility_fixture.dart';

const authorName = 'VeronikaSkylark';
const wording = 'Restored the azurite mosaic.';
const editedWording = 'Catalogued the obsidian collection.';
const privateNote = 'Спасибо за сапфиры!';
const requestId = 'Bshared000001';
const requestTitle = 'Malachite workshop';

typedef ReviewJob = ({
  String id,
  String card,
  String recipient,
  int attempts,
  String payload,
});

/// The writer, LISTEN session, application graph and second device have
/// independent connections. No background worker runs during a read test.
final class ReviewDeliveryFixture extends StatementVisibilityFixture {
  ReviewDeliveryFixture(super.session);

  final devices = _Devices();
  late final PgNotificationRecorder recorder;
  late final author = getIt<StatementAuthoringCase>();
  late final reviews = getIt<StatementReviewCase>();
  late final primary = getIt<TenturaDb>();
  late DateTime submitted;

  static Future<ReviewDeliveryFixture> provision({
    bool scores = false,
    String? lastInclusiveVersion,
  }) async {
    final suffix = scores
        ? '_mr'
        : lastInclusiveVersion == null
        ? ''
        : '_upgrade';
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_REVIEW_DELIVERY${suffix.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_review_delivery$suffix',
      useDevBindings: true,
    );
    final session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: scores,
      lastInclusiveVersion: lastInclusiveVersion,
    );
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    final f = ReviewDeliveryFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    if (!scores) {
      // Explicit trust only; no scores from a shared service in this suite.
      await f.pg.execute('DROP EXTENSION IF EXISTS pgmer2 CASCADE');
      await f.pg.execute(
        'DROP FUNCTION IF EXISTS public.mr_mutual_scores(text, text)',
      );
    }
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    getIt
      ..registerSingleton<FcmTokenRepositoryPort>(f.devices)
      ..registerSingleton<FcmBatchQueuePort>(f.devices)
      ..registerSingleton<FcmRemoteRepositoryPort>(f.devices)
      ..registerSingleton<EmailNotificationPort>(f.devices);
    await configureSessionDatabaseTestGraph(target.databaseEnv);
    addTearDown(f.primary.close);
    expect(getIt<BeaconNotificationPort>(), isA<BeaconNotificationService>());
    final listener = await Connection.open(
      target.databaseEnv.pgEndpoint,
      settings: target.databaseEnv.pgEndpointSettings,
    );
    addTearDown(listener.close);
    await listener.execute('LISTEN entity_changes');
    f.recorder = PgNotificationRecorder(listener.channels['entity_changes']);
    addTearDown(f.recorder.cancel);
    return f;
  }

  @override
  Future<void> reset() async {
    await super.reset();
    await pg.execute('''
TRUNCATE public.attention_channel_delivery, public.attention_channel_throttle,
         public.attention_occurrence, public.notification_preference CASCADE
''');
    await pg.execute('''
UPDATE public."user" SET display_name = '$authorName' WHERE id = '$a'
''');
    devices.sent.clear();
    devices._handedOff.clear();
    devices.pushTargets.clear();
    devices.emailTargets.clear();
    devices
      ..recipients = const {b}
      ..offline = false;
    submitted = DateTime.timestamp().subtract(const Duration(seconds: 1));
    await drain();
  }

  Future<StatementReceipt> send({String? linkedRequest}) => withClock(
    Clock.fixed(submitted),
    () => author.submit(
      authorId: a,
      subjectId: b,
      text: wording,
      submissionKey: 'restore',
      requestId: linkedRequest,
    ),
  );

  Future<StatementReceipt> edit(
    StatementReceipt original, {
    String? linkedRequest,
  }) => withClock(
    Clock.fixed(submitted.add(const Duration(seconds: 1))),
    () => author.edit(
      authorId: a,
      statementId: original.statementId,
      baseRevisionId: original.revisionId,
      submissionKey: 'catalogue',
      text: editedWording,
      requestId: linkedRequest,
    ),
  );

  /// An open Request in which [a] and [b] both take part.
  Future<void> shareRequest() async {
    await pg.execute('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('$requestId', '$d', '$requestTitle', '', ${BeaconKind.request.value},
        ${BeaconStatus.open.smallintValue}, false, now())
''');
    for (final person in [a, b]) {
      await pg.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$requestId', '$person', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted})
''');
    }
  }

  /// One pass of a freshly started production worker, so that no cadence
  /// interval can skip a job. Visibility and expiry are read at [now]; jobs that
  /// take the time from the worker itself still get the wall clock.
  Future<void> sweepAt(DateTime now) => withClock(Clock.fixed(now), () async {
    final worker = await getIt.getAsync<TaskWorkerCase>();
    await worker.tick();
    await getIt.resetLazySingleton<TaskWorkerCase>();
  });

  /// Only the shared score graph and its publication stamp change. There is
  /// no vote, block or relationship event for a pair handler to consume.
  Future<void> publishScores({required bool visible}) async {
    const context = kConstellationContext;
    final operation = visible
        ? "mr_put_edge(src, dst, 0.75::double precision, '$context', 0)"
        : "mr_delete_edge(src, dst, '$context'::text)";
    await pg.execute('''
SELECT $operation FROM (VALUES ('$a','$b'),('$b','$a')) e(src,dst)
''');
    await pg.execute('SELECT mr_sync(5000)');
    await pg.execute('SELECT public.mr_bump_publish_epoch()');
    expect(
      await people.mutuallyVisiblePeerIds(
        viewerId: b,
        peerIds: [a],
        context: context,
      ),
      visible ? equals({a}) : isEmpty,
      reason: 'Confirm the published graph before exercising the worker',
    );
    expect(await pg.execute('SELECT 1 FROM public.vote_user'), isEmpty);
    expect(await pg.execute('SELECT 1 FROM public.user_block'), isEmpty);
  }

  Future<AttentionSurfaceSummary> summary([String account = b]) =>
      getIt<AttentionQueryPort>().surfaceSummary(accountId: account);

  Future<void> expectUnread() async {
    final result = await summary();
    expect(result.forYouDot, isTrue);
    expect(result.historySummary.unreadTotal, 1);
    expect(result.historySummary.needsYouTotal, 0);
    expect(result.myDeskCount, 0);
    expect(result.myDeskDot, isFalse);
  }

  Future<void> empty([String account = b]) async {
    expect(await InboxRepository(primary).fetchByUserId(account), isEmpty);
    expect(await summary(account), const AttentionSurfaceSummary());
    final feed = await getIt<AttentionQueryPort>().attentionFeed(
      accountId: account,
      view: AttentionFeedView.all,
    );
    expect(feed.page.items, isEmpty);
    expect(feed.summary.unreadTotal, 0);
  }

  /// The IDs in a push or card link that can stand for a review.
  static Set<String> linkIds(String url) {
    final link = Uri.parse(url);
    final route = link.hasFragment ? Uri.parse(link.fragment) : link;
    return {...route.pathSegments, ...route.queryParameters.values};
  }

  /// Read the actual inbox page first, not StatementReviewCase.listReviews:
  /// the latter also includes approved revisions for profile management.
  /// There are no forwarded Requests in these accounts, so the page holds the
  /// review alone. Its ID and seen state come from the typed Activity receipt,
  /// and following that receipt must open exactly [revision].
  Future<String> card(
    StatementReceipt revision, {
    bool seen = false,
    bool secondDevice = false,
  }) async {
    final items = await InboxRepository(
      secondDevice ? db : primary,
    ).fetchByUserId(b);
    expect(items, hasLength(1), reason: 'One pending review in Activity');
    expect(items.single.userId, b);
    final attention = secondDevice
        ? AttentionRepository(db)
        : getIt<AttentionQueryPort>();
    final feed = await attention.attentionFeed(
      accountId: b,
      view: AttentionFeedView.all,
    );
    expect(feed.page.items, hasLength(1), reason: 'One receipt per review');
    final receipt = feed.page.items.single;
    expect(receipt.accountId, b);
    expect(receipt.id, isNotEmpty);
    expect(receipt.seenAt, seen ? isNotNull : isNull);
    final targets = {
      ?receipt.targetEntityId,
      ...linkIds(receipt.actionUrl),
    }.intersection({receipt.id, revision.revisionId});
    expect(targets, isNotEmpty, reason: 'The card must address its review');
    for (final target in targets) {
      final opened = await reviews.readReview(
        subjectId: b,
        revisionId: target,
      );
      expect(opened.revisionId, revision.revisionId);
    }
    return receipt.id;
  }

  Future<List<ReviewJob>> jobs() async => [
    for (final r in await pg.execute('''
SELECT id, receipt_id, account_id, attempts, payload::text
FROM public.attention_channel_delivery ORDER BY id
'''))
      (
        id: r[0]! as String,
        card: r[1]! as String,
        recipient: r[2]! as String,
        attempts: r[3]! as int,
        payload: r[4]! as String,
      ),
  ];

  Future<ReviewJob> queued() async {
    final rows = await jobs();
    expect(
      rows,
      hasLength(1),
      reason: 'Exactly one alert queued for the review',
    );
    expect(rows.single.recipient, b);
    return rows.single;
  }

  /// Observe the committed projection from outside the application. Neither
  /// an inbox read nor a summary read can repair a missed event or worker run.
  Future<List<String>> storedCards() async => [
    for (final row in await pg.execute('''
SELECT receipt_id FROM public.visible_attention_receipts('$b')
'''))
      row.single! as String,
  ];

  Future<void> _barrier(String token) => pg.execute(
    Sql.named("SELECT pg_notify('entity_changes', @payload)"),
    parameters: {
      'payload': jsonEncode({'entity': 'barrier', 'id': token}),
    },
  );

  Future<void> drain() => recorder.drain(sendBarrier: _barrier);

  /// Everything published since the last call, except the global Field
  /// marker. Trust changes and score publications emit that marker whether or
  /// not a review exists; it addresses nobody and carries no other data.
  Future<List<Map<String, dynamic>>> events() async {
    await recorder.flush(sendBarrier: _barrier);
    final result = [
      for (final event in recorder.messages)
        if (!_isFieldMarker(event)) event,
    ];
    recorder.messages.clear();
    return result;
  }

  static bool _isFieldMarker(Map<String, dynamic> event) => equals({
    'event': 'update',
    'entity': 'constellation_field',
    'id': 'global',
    'user_ids': <Object?>[],
  }).matches(event, {});

  /// Runs [action] and returns every log record and print it caused, at every
  /// level, including attached errors and stack traces.
  Future<String> logsOf(Future<void> Function() action) async {
    final lines = <String>[];
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    final records = Logger.root.onRecord.listen(
      (r) => lines.add('${r.message} ${r.object} ${r.error} ${r.stackTrace}'),
    );
    try {
      await runZoned(
        action,
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => lines.add(line),
        ),
      );
    } finally {
      Logger.root.level = level;
      await records.cancel();
    }
    return lines.join('\n');
  }

  /// Existing entity events carry the acting account. That may be a visible
  /// author, but a [hidden] review must not name them, even as the actor.
  Future<void> expectInvalidation(
    StatementReceipt revision, {
    bool hidden = false,
  }) async {
    final changes = await events();
    // Votes and blocks also produce ordinary relationship and Field fan-out,
    // independent of whether either endpoint has pending reviews.
    final delivery = changes.where(
      (e) => !{'relationship', 'constellation_field'}.contains(e['entity']),
    );
    for (final event in changes) {
      for (final secret in [
        authorName,
        revision.statementId,
        revision.revisionId,
        wording,
      ]) {
        expect(jsonEncode(event), isNot(contains(secret)));
      }
    }
    expect(
      delivery,
      isNotEmpty,
      reason: 'Activity must refetch without polling',
    );
    for (final event in delivery) {
      expect(event['entity'], 'notification');
      expect(event['user_ids'], [b]);
      expect(event['id'], b);
      if (hidden) expect(jsonEncode(event), isNot(contains(a)));
    }
  }
}

/// Capture both immediate and batched FCM hand-offs synchronously, before
/// any coalescing can hide duplicate sends. All channel policy is real.
final class _Devices extends Fake
    implements
        FcmTokenRepositoryPort,
        FcmRemoteRepositoryPort,
        FcmBatchQueuePort,
        EmailNotificationPort {
  final sent = <FcmNotificationEntity>[];
  final _handedOff = <(String, FcmNotificationEntity)>[];

  /// The pushes in [sent] that went to the device of [account].
  List<FcmNotificationEntity> sentTo(String account) => [
    for (final (token, message) in _handedOff)
      if (token == 'device-$account') message,
  ];

  Set<String> recipients = const {b};
  // Record before assertions: delivery workers may catch a bad hand-off.
  final pushTargets = <(String, String?, String?, NotificationKind?)>[];
  final emailTargets = <(String, String, String)>[];
  int get emails => emailTargets.length;

  void _record(Iterable<String> tokens, FcmNotificationEntity message) {
    final token = tokens.join(',');
    pushTargets.add((token, message.actionUrl, message.beaconId, message.kind));
    expect(recipients.map((id) => 'device-$id'), contains(token));
    _handedOff.add((token, message));
  }

  /// Fails the hand-off the way an unreachable token store would.
  bool offline = false;

  @override
  Future<Iterable<FcmTokenEntity>> getTokensByUserId(String userId) async {
    if (offline) throw StateError('Token store unavailable');
    return [
      FcmTokenEntity(
        userId: userId,
        appId: UuidValue.fromString('00000000-0000-4000-8000-000000000001'),
        platform: 'web',
        token: 'device-$userId',
        createdAt: DateTime.utc(2026),
        lastRefreshedAt: DateTime.utc(2026),
      ),
    ];
  }

  @override
  Future<List<Exception>> sendChatNotification({
    required Iterable<String> fcmTokens,
    required FcmNotificationEntity message,
  }) async {
    _record(fcmTokens, message);
    expect(fcmTokens, hasLength(1));
    sent.add(message);
    return const [];
  }

  @override
  void enqueue({
    required String receiverId,
    required Set<String> fcmTokens,
    required FcmNotificationEntity message,
  }) {
    _record(fcmTokens, message);
    expect(recipients, contains(receiverId));
    expect(fcmTokens, {'device-$receiverId'});
    sent.add(message);
  }

  @override
  void dispose() {}

  @override
  Future<void> considerImmediate({
    required String recipientUserId,
    required NotificationKind kind,
    required String beaconId,
    required String channelCollapseKey,
    required String title,
    required String body,
    required String actionUrl,
    required bool pushDelivered,
    NotificationCopy? copy,
  }) async {
    emailTargets.add((recipientUserId, actionUrl, channelCollapseKey));
  }

  @override
  Future<bool> considerImmediateByCategory({
    required String recipientUserId,
    required String channelCollapseKey,
    required String title,
    required String body,
    required String actionUrl,
    required String categoryScope,
  }) async {
    emailTargets.add((recipientUserId, actionUrl, channelCollapseKey));
    return false;
  }
}
