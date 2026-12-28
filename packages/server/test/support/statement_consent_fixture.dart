import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:mockito/mockito.dart' show Fake;
import 'package:postgres/postgres.dart' show Connection;
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/service/pg_notification_connection.dart';
import 'package:tentura_server/data/service/pg_notification_service.dart';
import 'package:tentura_server/domain/entity/fcm_message_entity.dart';
import 'package:tentura_server/domain/entity/fcm_token_entity.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/notification/notification_copy_renderer.dart';
import 'package:tentura_server/domain/port/email_notification_port.dart';
import 'package:tentura_server/domain/port/fcm_batch_queue_port.dart';
import 'package:tentura_server/domain/port/fcm_remote_repository_port.dart';
import 'package:tentura_server/domain/port/fcm_token_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_channel_delivery_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart' show Env;

import 'disposable_pg_target.dart';
import 'session_database_di_harness.dart';
import 'statement_consent_runner.dart';
import 'statement_visibility_fixture.dart' show StatementVisibilityFixture;

/// The author writes about the subject; two others look at the subject's
/// profile. An access token only takes a hexadecimal account ID.
const authorId = 'U5b000000000a';
const subjectId = 'U5b000000000b';
const viewerId = 'U5b000000000c';
const secondViewerId = 'U5b000000000d';
const consentActors = [authorId, subjectId, viewerId, secondViewerId];

const authorName = 'VeronikaSkylark';

/// The line break and the Cyrillic word are escaped or encoded in transit.
const statementText = 'Repaired the azurite mosaic — twice.\n  Дважды.';

/// The refusal for a revision that is hidden, removed, withdrawn or unknown.
const notFoundCode = '1002';

typedef Json = Map<String, Object?>;

/// Why a run on a machine with a model bundle cannot show that none is needed,
/// or false where there is none. For the `skip` argument of a test.
final Object encoderIsConfigured =
    (Platform.environment['TENTURA_ENCODER_DIR'] ?? '').isEmpty
    ? false
    : 'TENTURA_ENCODER_DIR is set. Unset it to prove independence from it';

typedef _Operation = ({
  bool mutation,
  Map<String, String> args,
  String selection,
});

const _revision = {'revisionId': 'String!'};
const _attributed =
    'statementId revisionId authorId subjectId text requestId requestTitle';
const consentReceiptFields =
    'id category kind priority title body actionUrl createdAt seenAt '
    'collapsedCount beaconId coordinationItemId actorUserId sourceEventKey '
    'destinationKind targetEntityId presentationKey presentationPayloadJson '
    'requiresAction attentionThreadKey surface itemKind provenanceJson '
    'beaconAuthorId beaconAuthorName beaconTitle';

const _operations = <String, _Operation>{
  'statementSubmit': (
    mutation: true,
    args: {
      'subjectId': 'String!',
      'text': 'String!',
      'submissionKey': 'String!',
    },
    selection:
        '{ statementId revisionId subjectId receipt submittedAt expiresAt }',
  ),
  'statementDecide': (
    mutation: true,
    args: {..._revision, 'decision': 'String!'},
    selection: '',
  ),
  'statementRemove': (mutation: true, args: _revision, selection: ''),
  'statementWithdraw': (
    mutation: true,
    args: {'statementId': 'String!'},
    selection: '',
  ),
  'statementOwnList': (
    mutation: false,
    args: {},
    selection:
        '{ statementId revisionId subjectId text status submittedAt '
        'expiresAt requestId requestTitle }',
  ),
  'statementReviewList': (
    mutation: false,
    args: {},
    selection: '{ $_attributed decision }',
  ),
  'statementReviewDetail': (
    mutation: false,
    args: _revision,
    selection: '{ $_attributed decision }',
  ),
  'statementProfileList': (
    mutation: false,
    args: {'subjectId': 'String!'},
    selection: '{ $_attributed }',
  ),
  'statementProfileDetail': (
    mutation: false,
    args: _revision,
    selection: '{ $_attributed }',
  ),
  'attentionFeed': (
    mutation: false,
    args: {'view': 'String!'},
    selection:
        '{ summary { unreadTotal needsYouTotal } page { nextCursor '
        'items { $consentReceiptFields eventsPreview { $consentReceiptFields } } } }',
  ),
  'attentionSurfaceSummary': (
    mutation: false,
    args: {},
    selection:
        '{ unreadTotal needsYouTotal myDeskDot myDeskCount forYouDot '
        'forYouSweepEligible forYouReceiptSweepEligible }',
  ),
};

/// Four accounts that sign in and talk to the production root router over a
/// disposable database. Pushes and emails end in [channels].
final class StatementConsentFixture extends StatementVisibilityFixture {
  StatementConsentFixture._(super.session);

  static final _origin = Uri.parse('http://127.0.0.1:2080');

  final channels = RecordingChannels();
  final _tokens = <String, String>{};
  late final Handler _handler;
  Handler get handler => _handler;
  late final List<String> _statementTables;

  /// Call from `setUpAll`. With [scores], only MeritRank can make two people
  /// visible to each other; otherwise there is no MeritRank at all. Whatever
  /// [register] puts into getIt replaces the production registration. Without
  /// a [semanticSearchTimeout], search waits for the encoder as in production.
  static Future<StatementConsentFixture> provision({
    bool scores = false,
    bool realtime = false,
    Env Function(Env)? serverEnvironment,
    void Function()? register,
    Duration? semanticSearchTimeout,
    ({String version, Future<void> Function(Connection) seed})? upgrade,
  }) async {
    final suffix = scores ? '_mr' : '';
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_STATEMENT_CONSENT${suffix.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_statement_consent$suffix',
      useDevBindings: true,
      semanticSearchTimeout: semanticSearchTimeout,
    );
    final session = await setUpDisposablePgWriter(
      target: target,
      createPgmer2Extension: scores,
      lastInclusiveVersion: upgrade?.version,
    );
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    final f = StatementConsentFixture._(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    if (upgrade != null) {
      await upgrade.seed(f.pg);
      await migrateDbSchema(f.pg);
    }
    if (!scores) {
      await f.pg.execute('DROP EXTENSION IF EXISTS pgmer2 CASCADE');
      await f.pg.execute(
        'DROP FUNCTION IF EXISTS public.mr_mutual_scores(text, text)',
      );
    }
    final tables = await f.pg.execute(r'''
SELECT tablename FROM pg_tables WHERE schemaname = 'public'
  AND (tablename IN ('attributed_statement', 'complaint')
       OR tablename LIKE 'statement\_%')
''');
    f._statementTables = [for (final row in tables) row.single! as String];
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    getIt
      ..registerSingleton<FcmTokenRepositoryPort>(f.channels)
      ..registerSingleton<FcmBatchQueuePort>(f.channels)
      ..registerSingleton<FcmRemoteRepositoryPort>(f.channels)
      ..registerSingleton<EmailNotificationPort>(f.channels);
    register?.call();
    if (realtime) {
      // Install the real LISTEN service before the session harness supplies
      // its offline default. The router subscribes when DI constructs it.
      getIt.registerSingletonAsync<PgNotificationService>(
        () => PgNotificationService.create(
          target.databaseEnv,
          const PostgresNotificationConnector(),
        ),
        dispose: (service) => service.dispose(),
      );
    }
    await configureSessionDatabaseTestGraph(
      serverEnvironment?.call(target.databaseEnv) ?? target.databaseEnv,
    );
    addTearDown(getIt<TenturaDb>().close);
    f._handler = (await getIt.getAsync<RootRouter>()).routeHandler();
    return f;
  }

  /// Four fresh accounts that cannot see each other, and nothing else.
  @override
  Future<void> reset() async {
    await pg.execute('TRUNCATE public."user" CASCADE');
    await pg.execute('DELETE FROM public.person_visible_set_cache');
    // Some rows deliberately survive the deletion of the people involved.
    await pg.execute('''
TRUNCATE ${_statementTables.map((t) => 'public."$t"').join(', ')},
         public.attention_channel_delivery, public.attention_channel_throttle,
         public.attention_occurrence, public.notification_preference CASCADE
''');
    await insertUsers(consentActors);
    await pg.execute('''
UPDATE public."user" SET display_name = '$authorName' WHERE id = '$authorId'
''');
    _tokens.clear();
    channels.pushes.clear();
    channels.emails.clear();
  }

  Future<void> newSession(String actor) async {
    _tokens[actor] = await signIn(actor);
  }

  Future<String> signIn(String actor) async {
    final sessions = getIt<SessionCase>();
    final session = await sessions.createSession(accountId: actor);
    final response = await _handler(
      Request(
        'POST',
        _origin.resolve('/api/v2/session/access-token'),
        headers: {'cookie': '${sessions.sessionCookieName()}=$session'},
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return (jsonDecode(body) as Json)['access_token']! as String;
  }

  /// Sends one operation as a signed-in [actor], and returns the response
  /// whether it succeeded or was refused.
  Future<ConsentExchange> send(
    String actor,
    String operation, [
    Json variables = const {},
  ]) async {
    final (:mutation, :args, :selection) = _operations[operation]!;
    final declared = [
      for (final key in variables.keys) '\$$key: ${args[key]!}',
    ].join(', ');
    final passed = [
      for (final key in variables.keys) '$key: \$$key',
    ].join(', ');
    final raw = await execute(
      actor,
      '${mutation ? 'mutation' : 'query'}'
      '${declared.isEmpty ? '' : '($declared)'} { $operation'
      '${passed.isEmpty ? '' : '($passed)'} $selection }',
      variables,
    );
    return (
      actor: actor,
      operation: operation,
      variables: variables,
      raw: raw,
    );
  }

  /// Sends any [document] as a signed-in [actor], and returns the raw body.
  Future<String> execute(
    String actor,
    String document, [
    Json variables = const {},
  ]) async {
    final response = await _handler(
      Request(
        'POST',
        _origin.resolve('/api/v2/graphql'),
        headers: {
          'authorization': 'Bearer ${_tokens[actor] ??= await signIn(actor)}',
          'content-type': 'application/json',
        },
        body: jsonEncode({'query': document, 'variables': variables}),
      ),
    );
    final raw = await response.readAsString();
    expect(response.statusCode, 200, reason: '$document: $raw');
    return raw;
  }

  Future<T> call<T extends Object>(
    String actor,
    String operation, [
    Json variables = const {},
  ]) async {
    final (:raw, actor: _, operation: _, variables: _) = await send(
      actor,
      operation,
      variables,
    );
    final body = jsonDecode(raw) as Json;
    expect(body['errors'], anyOf(isNull, isEmpty), reason: '$operation: $raw');
    final result = (body['data']! as Json)[operation];
    expect(result, isA<T>(), reason: '$operation: $raw');
    return result! as T;
  }

  Future<void> refused(String actor, String operation, Json variables) async {
    final reply = await send(actor, operation, variables);
    final errors = (jsonDecode(reply.raw) as Json)['errors'] as List<Object?>?;
    final extensions = (errors?.firstOrNull as Json?)?['extensions'] as Json?;
    expect(
      extensions?['code'],
      notFoundCode,
      reason: '$operation: ${reply.raw}',
    );
  }

  /// Hands off the pushes and emails that are due after [later].
  Future<void> deliverDue(Duration later) async {
    final now = DateTime.timestamp().add(later);
    await withClock(
      Clock.fixed(now),
      () => getIt<AttentionChannelDeliveryCase>().runDue(
        workerId: 'consent',
        now: now,
      ),
    );
  }

  /// Semantic search is off and this process has loaded no native encoder.
  void expectNoSemanticSearch() {
    expect(encoderIsConfigured, isFalse);
    expect(
      Platform.environment['SEMANTIC_SEARCH_ENABLED'],
      anyOf(isNull, isEmpty, 'false'),
    );
    expect(
      File('/proc/self/maps').readAsStringSync(),
      allOf(
        isNot(contains('libstatement_encoder')),
        isNot(contains('libonnxruntime')),
      ),
    );
  }

  Future<Json> submitStatement({
    String author = authorId,
    String text = statementText,
  }) => call<Json>(author, 'statementSubmit', {
    'subjectId': subjectId,
    'text': text,
    'submissionKey': 'consent-$author',
  });

  Future<List<Object?>> own([String actor = authorId]) =>
      call(actor, 'statementOwnList');
  Future<List<Object?>> reviews([String actor = subjectId]) =>
      call(actor, 'statementReviewList');
  Future<List<Object?>> profile([String actor = viewerId]) =>
      call(actor, 'statementProfileList', const {'subjectId': subjectId});
  Future<Json> feed([String actor = subjectId]) =>
      call(actor, 'attentionFeed', const {'view': 'all'});
  Future<Json> summary([String actor = subjectId]) =>
      call(actor, 'attentionSurfaceSummary');

  Future<void> expectNoActivity(String actor) async {
    expect(await feed(actor), {
      'summary': {'unreadTotal': 0, 'needsYouTotal': 0},
      'page': {'items': isEmpty, 'nextCursor': null},
    });
    expect(
      await summary(actor),
      allOf(
        containsPair('unreadTotal', 0),
        containsPair('needsYouTotal', 0),
        containsPair('myDeskCount', 0),
        containsPair('forYouDot', false),
      ),
    );
  }

  Future<void> expectNothing(String actor) async {
    expect(await own(actor), isEmpty, reason: actor);
    expect(await reviews(actor), isEmpty, reason: actor);
    expect(await profile(actor), isEmpty, reason: actor);
    await expectNoActivity(actor);
  }

  /// Every way [actor] can come across a statement about the subject.
  /// Knowing [revisionId], as from an old link, must not help either.
  Future<List<ConsentExchange>> readAll(
    String actor, {
    required String revisionId,
  }) async => [
    await send(actor, 'statementOwnList'),
    await send(actor, 'statementReviewList'),
    await send(actor, 'statementProfileList', const {'subjectId': subjectId}),
    await send(actor, 'attentionFeed', const {'view': 'all'}),
    await send(actor, 'attentionSurfaceSummary'),
    await send(actor, 'statementReviewDetail', {'revisionId': revisionId}),
    await send(actor, 'statementProfileDetail', {'revisionId': revisionId}),
  ];
}

/// How a suite makes two people see each other, or stop.
abstract interface class ConsentVisibility {
  Future<void> show(String left, String right);
  Future<void> hide(String left, String right);
}

final class ExplicitTrustVisibility implements ConsentVisibility {
  const ExplicitTrustVisibility(this._f);

  final StatementConsentFixture _f;

  @override
  Future<void> show(String left, String right) => _f.trust(left, right);

  @override
  Future<void> hide(String left, String right) => _f.disconnect(left, right);
}

/// Scores in the shared MeritRank service, without any vote or block. Reach
/// is transitive, so hiding [hide]'s right person removes all their edges,
/// and showing the pair again puts those back.
final class ScoreVisibility implements ConsentVisibility {
  ScoreVisibility(this._f);

  final StatementConsentFixture _f;
  final _edges = <(String, String)>{};
  final _cut = <(String, String)>{};

  @override
  Future<void> show(String left, String right) async {
    final added = {(left, right), ..._cut};
    _cut.clear();
    _edges.addAll(added);
    await _publish(added, enabled: true);
    await _expectMutual(left, right, visible: true);
  }

  @override
  Future<void> hide(String left, String right) async {
    final removed = {
      for (final edge in _edges)
        if (edge.$1 == right || edge.$2 == right) edge,
    };
    _edges.removeAll(removed);
    _cut.addAll(removed);
    await _publish(removed, enabled: false);
    await _expectMutual(left, right, visible: false);
  }

  /// Other suites share the service, so leave no edge between these people.
  Future<void> clear() async {
    _edges.clear();
    _cut.clear();
    await _publish({
      for (final (i, left) in consentActors.indexed)
        for (final right in consentActors.skip(i + 1)) (left, right),
    }, enabled: false);
  }

  Future<void> _publish(
    Set<(String, String)> pairs, {
    required bool enabled,
  }) async {
    const context = kConstellationContext;
    final rows = [
      for (final (left, right) in pairs)
        "('$left','$right'),('$right','$left')",
    ].join(',');
    final operation = enabled
        ? "mr_put_edge(src, dst, 0.75::double precision, '$context', 0)"
        : "mr_delete_edge(src, dst, '$context'::text)";
    await _f.pg.execute('SELECT $operation FROM (VALUES $rows) e(src,dst)');
    await _f.pg.execute('SELECT mr_sync(5000)');
    await _f.pg.execute('SELECT public.mr_bump_publish_epoch()');
  }

  Future<void> _expectMutual(
    String left,
    String right, {
    required bool visible,
  }) async => expect(
    await _f.people.mutuallyVisiblePeerIds(
      viewerId: left,
      peerIds: [right],
      context: kConstellationContext,
    ),
    visible ? {right} : isEmpty,
    reason: 'Scores alone decide whether $left and $right see each other',
  );
}

/// Records what leaves for a device or a mailbox. Everyone has one device,
/// named after the account.
final class RecordingChannels extends Fake
    implements
        FcmTokenRepositoryPort,
        FcmRemoteRepositoryPort,
        FcmBatchQueuePort,
        EmailNotificationPort {
  /// The accounts pushes were handed off for.
  final pushes = <String>[];

  /// The accounts emails were handed off for.
  final emails = <String>[];

  @override
  Future<Iterable<FcmTokenEntity>> getTokensByUserId(String userId) async => [
    FcmTokenEntity(
      userId: userId,
      appId: UuidValue.fromString('00000000-0000-4000-8000-000000000001'),
      platform: 'web',
      token: userId,
      createdAt: DateTime.utc(2026),
      lastRefreshedAt: DateTime.utc(2026),
    ),
  ];

  @override
  Future<List<Exception>> sendChatNotification({
    required Iterable<String> fcmTokens,
    required FcmNotificationEntity message,
  }) async {
    pushes.addAll(fcmTokens);
    return const [];
  }

  @override
  void enqueue({
    required String receiverId,
    required Set<String> fcmTokens,
    required FcmNotificationEntity message,
  }) => pushes.add(receiverId);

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
  }) async => emails.add(recipientUserId);

  @override
  Future<bool> considerImmediateByCategory({
    required String recipientUserId,
    required String channelCollapseKey,
    required String title,
    required String body,
    required String actionUrl,
    required String categoryScope,
  }) async {
    emails.add(recipientUserId);
    return false;
  }
}
