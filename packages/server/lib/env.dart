import 'dart:io';
import 'dart:math';
import 'package:logging/logging.dart';
import 'package:injectable/injectable.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:postgres/postgres.dart'
    show ConnectionSettings, Endpoint, PoolSettings, SslMode;

import 'consts.dart';
import 'domain/util/contact_match_key_ring.dart';
import 'utils/ip_network.dart';

export 'consts.dart';

String resolveServerEnvironment(String? environment) =>
    environment == Environment.dev ? Environment.dev : Environment.prod;

/// Actor-account convergence is the final mode; only an explicit `false`
/// activates the compatibility/rollback filter.
bool resolveRealtimeActorEchoEnabled(String? value) =>
    value?.trim().toLowerCase() != 'false';

bool resolveAttentionV1ShadowEnabled(String? value) =>
    value?.trim().toLowerCase() == 'true';

/// How much longer than the statement bound a request waits for the pool.
const _pgPoolWaitMargin = Duration(seconds: 5);

String? _nonEmptyEnv(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

/// Parses compact durations from env (`6h`, `30m`). Returns null when unset/invalid.
Duration? _parseEnvDuration(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  final match = RegExp(r'^(\d+)(h|m)$').firstMatch(value);
  if (match != null) {
    final amount = int.parse(match.group(1)!);
    return match.group(2) == 'h'
        ? Duration(hours: amount)
        : Duration(minutes: amount);
  }
  return null;
}

/// Baked minimum client semver; bump when shipping breaking client changes.
///
/// Raised to 5.6.38 for the commitment-truth-rework core release (plan
/// docs/plans/commitment-truth-rework-plan.md §12.3): after P3.5, the server
/// computes `beaconClose`'s review requirement from ever-acknowledged
/// commitment history, not from currently-active offers. Older clients still
/// compute their `expectedRequiresReview` guess from active offers only
/// and will systematically mismatch on any request where a helper withdrew or
/// was released, hitting `closeBranchConflict` on every close attempt. P3.11
/// fixes the client to read the server-provided counter instead, so this gate
/// must exclude clients built before that fix shipped.
///
/// Raised to 7.0.0 for the nested-requests release (plan
/// docs/plans/nested-requests-implementation-plan.md): ask/promise/blocker
/// coordination-item mutations and their client surfaces are retired in favor
/// of General-only Discussion plus parent/child beacon nesting. Older clients
/// still send the retired mutations and render the retired UI, which no
/// longer resolves against the current schema, so this gate must exclude
/// clients built before that release shipped.
/// Raised to 7.6.0 for Constellation pinning (plan
/// docs/plans/constellation-pinning-plan.md): account-owned anchor mutations,
/// private anchor invalidations, and the map/text controls ship as one
/// coordinated contract. The release deliberately does not support an older
/// client against the new anchor surface.
/// Raised to 7.19.0 for request-centric attention (plan
/// docs/plans/request-centric-attention-plan.md, D19/U18c). The cutover is
/// coordinated with **no dual-behaviour window**: the backfill reinterprets
/// existing receipts, the surface summary drops `activityUnreadTotal`,
/// `myWorkUnreadTotal` and `needsYouTotal`, and the surfaces read
/// `forYouDot` / `forYouSweepEligible` / `myDeskDot` / `myDeskCount` instead.
/// The client work of this plan all landed under version 7.18.0 without a
/// bump, so 7.18.0 is a version a *pre*-cutover build carries and the floor
/// must sit strictly above it. U19 ships the matching 7.19.0 in
/// `packages/client/pubspec.yaml` and its `web/index.html` cache-buster;
/// until it does, this floor rejects every client, which is the intended
/// shape of a one-release cutover and not a bug to soften.
/// Raised to 7.41.0 for the request plan («либретто», #220, plan
/// docs/plans/request-plan-libretto-plan.md): plan obligations (`planStepDue`,
/// `planStepTurn`, `planChangePending`) need the Plan UI and «Понятно» to
/// clear, so clients without it must be gated.
/// Raised to 7.42.0 for the interactive Constellation protocol switch (#235,
/// U26): clients must use batch anchor apply instead of retired upsert/delete
/// mutations. The client version and web bootstrap cache-buster ship together.
/// Raised to 7.45.0 for next-step revisions (#517): `BeaconRoomNowLineUpdate`
/// requires `baseRevision`, which older clients do not send.
/// Raised to 7.46.0 for who-did-what events (#528, #486): old clients render
/// kind-8 edit lines as empty bubbles and don't use `beaconCantHelp`.
/// Raised to 7.57.0 for post lifetime (#763): old clients know nothing of
/// `expires_at`, archived Posts or the new shorten/close mutations.
/// Raised to 7.58.0 for the QA batch of 2026-10-24 (#482 voter list for the
/// poll author, #337 Updates search by actor, #545 first-load gate).
/// Raised to 7.59.14 for the Posts list fields of 2026-10-25 (#719
/// `forwardedById`/`forwardedByName`, #767 `lastMessageIsRoot`).
/// Raised to 7.60.0 for the QA batch of 2026-10-28 C (#525 per-card unread
/// count, #766 seen-by and typing, #770 declined-offer state, #771 invitation
/// expiry, #797 undo-decline mutation).
/// Raised to 7.62.0 for the notification identity release (#1303: actor names
/// and Request titles in notifications, `relatedBeaconTitle` on
/// `AttentionReceipt`).
/// Raised to 7.63.0 for the released baton-together partner role and mutations.
/// Raised for the coordinated #781 release.
/// Raised to 7.92.0: older clients send the removed `recipientBandProvenance`
/// argument to `beaconForward`, which fails GraphQL validation.
/// Raised to 7.93.0 for Statements: m0440 retires the legacy schema.
const kDefaultMinClientVersion = '7.93.0';

class Env {
  Env({
    // Common
    Level? logLevel,
    String? environment,
    bool? isDebugModeOn,
    int? workersCount,
    Uri? serverUri,
    String? trustedProxyCidrs,
    bool? printEnv,

    // Search by meaning
    bool? fieldActivityEnabled,
    bool? semanticSearchEnabled,
    Duration? semanticSearchTimeout,
    String? semanticHealthToken,
    Duration? searchIndexRetryDelay,
    String? encoderLibrary,
    String? encoderDirectory,

    // Auth
    bool? isNeedInvite,
    Duration? jwtExpiresIn,
    Duration? sessionExpiresIn,
    Duration? invitationTTL,
    String? publicKey,
    String? privateKey,
    String? publicOrigin,
    String? googleClientId,
    String? googleClientSecret,
    String? googleIosClientId,
    String? telegramLoginClientId,
    String? telegramLoginClientSecret,
    bool? oauthPreloadEnabled,
    bool? agentApiEnabled,
    bool? devMcpEnabled,
    String? devMcpToken,
    String? agentTermsVersion,
    String? resendApiKey,
    String? resendFromEmail,
    String? complaintEmail,
    String? emailDebugSinkDir,
    bool? qaAuthEnabled,
    String? qaAuthToken,
    bool? qaSimpleLoginMode,
    List<String>? qaEmailDomains,
    bool? suppressTestDomainEmails,
    String? unsubscribeSigningSecret,
    String? genealogyNodeKeySecret,
    String? contactMatchHmacKeys,
    Duration? emailNotifCooldown,
    int? emailDigestHour,
    Duration? emailAuthTtl,
    Duration? emailAuthRateLimitWindow,
    int? emailAuthMaxPerEmail,
    int? emailAuthMaxPerIp,
    int? emailAuthMaxPerInvite,
    Duration? beaconCreateRateWindow,
    int? beaconCreateMaxPerUser,
    int? blockRateLimitPerDay,
    int? blockCascadeMaxDepth,
    int? blockCascadeMaxRows,
    int? blockCascadeBatchSize,
    Duration? blockReleaseSweepInterval,
    Duration? roomMessageRateWindow,
    int? roomMessageMaxPerUser,
    Duration? factEditRateWindow,
    int? factEditRateMax,
    int? factCopyRateMax,
    int? factSearchRateMax,
    bool? planEnabled,
    int? uploadDailyCapBytes,

    // Web server
    String? bindAddress,
    int? listenWebPort,
    bool? realtimeActorEchoEnabled,
    Duration? constellationFieldBroadcastWindow,
    double? constellationDbRefreshShare,
    int? constellationDbMaxConcurrent,
    bool? attentionV1ShadowEnabled,
    String? minClientVersion,

    // Postgres
    String? pgHost,
    int? pgPort,
    String? pgDatabase,
    String? pgUsername,
    String? pgPassword,
    int? maxConnectionAge,
    int? maxConnectionCount,
    int? pgStatementTimeoutMs,

    // S3 storage
    String? kS3AccessKey,
    String? kS3SecretKey,
    String? kS3Endpoint,
    String? kS3Bucket,
    bool? kS3PathStyle,
    bool? kS3UseSSL,

    // Task Worker
    Duration? taskOnEmptyDelay,

    // Meritrank service
    Duration? meritrankCalculateTimeout,
    int? meritrankWalksCacheSize,
    int? meritrankSnapshotsMb,
    double? forwardNoEffectCount,
    Duration? forwardMinOpportunity,
    Duration? trustSweepInterval,
    Duration? trustSweepRetry,
    int? trustSweepBatchSize,
    Duration? trustSweepTimeBudget,
    int? contactResolutionBatchSize,
    int? contactResolutionRunRowBudget,
    Duration? contactResolutionRunTimeBudget,
    Duration? contactResolutionSweepInterval,
    bool? trustBudRouteCreditEnabled,

    // User presence (WS offline delay; env CHAT_OFFLINE_DELAY)
    Duration? chatStatusOfflineAfterDelay,

    // Firebase
    String? fbAppId,
    String? fbApiKey,
    String? fbSenderId,
    String? fbProjectId,
    String? fbAuthDomain,
    String? fbStorageBucket,
    String? fbClientEmail,
    String? fbPrivateKey,
    String? fbClientId,
    Duration? fbAccessTokenExpiresIn,

    // Sentry
    String? sentryDsn,
    String? sentryRelease,
    String? sentryDist,
    double? sentryTracesSampleRate,
  }) : // Common
       printEnv = printEnv ?? _envIsTrue('PRINT_ENV'),
       isDebugModeOn = isDebugModeOn ?? _envIsTrue('DEBUG_MODE'),
       environment = environment ?? _env['ENVIRONMENT'] ?? Environment.prod,
       serverUri = serverUri ?? Uri.parse(kServerName),
       trustedProxyCidrs = IpNetwork.parseList(
         trustedProxyCidrs ?? _env['TRUSTED_PROXY_CIDRS'] ?? '',
       ),
       workersCount =
           workersCount ??
           _envInt('WORKERS_COUNT') ??
           Platform.numberOfProcessors,

       fieldActivityEnabled =
           fieldActivityEnabled ?? _envIsTrue('FIELD_ACTIVITY_ENABLED'),

       // Search by meaning
       semanticSearchEnabled =
           semanticSearchEnabled ?? _envIsTrue('SEMANTIC_SEARCH_ENABLED'),
       semanticSearchTimeout =
           semanticSearchTimeout ??
           Duration(
             milliseconds: _envInt('SEMANTIC_SEARCH_TIMEOUT_MS') ?? 500,
           ),
       semanticHealthToken =
           semanticHealthToken ?? _env['SEMANTIC_HEALTH_TOKEN'] ?? '',
       searchIndexRetryDelay =
           searchIndexRetryDelay ??
           Duration(
             milliseconds: _envInt('SEARCH_INDEX_RETRY_DELAY_MS') ?? 60000,
           ),
       encoderLibrary = encoderLibrary ?? _env['TENTURA_ENCODER_LIBRARY'] ?? '',
       encoderDirectory = encoderDirectory ?? _env['TENTURA_ENCODER_DIR'] ?? '',

       // Auth
       invitationTTL = invitationTTL ?? kInvitationTTL,
       jwtExpiresIn = jwtExpiresIn ?? const Duration(seconds: kJwtExpiresIn),
       sessionExpiresIn =
           sessionExpiresIn ??
           Duration(
             seconds: _envInt('SESSION_EXPIRES_IN') ?? kSessionExpiresIn,
           ),
       isNeedInvite = isNeedInvite ?? _envIsTrue('NEED_INVITE'),
       publicOrigin = publicOrigin ?? kServerName,
       googleClientId = googleClientId ?? _env['GOOGLE_CLIENT_ID'] ?? '',
       googleClientSecret =
           googleClientSecret ?? _env['GOOGLE_CLIENT_SECRET'] ?? '',
       googleIosClientId =
           googleIosClientId ?? _env['GOOGLE_IOS_CLIENT_ID'] ?? '',
       telegramLoginClientId =
           telegramLoginClientId ?? _env['TELEGRAM_LOGIN_CLIENT_ID'] ?? '',
       telegramLoginClientSecret =
           telegramLoginClientSecret ??
           _env['TELEGRAM_LOGIN_CLIENT_SECRET'] ??
           '',
       oauthPreloadEnabled =
           oauthPreloadEnabled ?? _envIsTrue('OAUTH_PRELOAD_ENABLED'),
       agentApiEnabled = agentApiEnabled ?? _envIsTrue('AGENT_API_ENABLED'),
       devMcpEnabled = devMcpEnabled ?? _envIsTrue('DEV_MCP_ENABLED'),
       _devMcpToken = devMcpToken ?? _env['DEV_MCP_TOKEN'] ?? '',
       agentTermsVersion =
           switch ((agentTermsVersion ?? _env['AGENT_TERMS_VERSION'])?.trim()) {
             final String version when version.isNotEmpty => version,
             _ => '2026-12-29-r7',
           },
       resendApiKey = resendApiKey ?? _env['RESEND_API_KEY'] ?? '',
       resendFromEmail = resendFromEmail ?? _env['RESEND_FROM_EMAIL'] ?? '',
       complaintEmail = complaintEmail ?? _env['COMPLAINT_EMAIL'] ?? '',
       emailDebugSinkDir =
           emailDebugSinkDir ?? _env['EMAIL_DEBUG_SINK_DIR'] ?? '',
       qaAuthEnabled = qaAuthEnabled ?? _envIsTrue('QA_AUTH_ENABLED'),
       qaAuthToken = qaAuthToken ?? _env['QA_AUTH_TOKEN'] ?? '',
       qaSimpleLoginMode =
           qaSimpleLoginMode ?? _envIsTrue('QA_SIMPLE_LOGIN_MODE'),
       qaEmailDomains =
           qaEmailDomains ??
           (_env['QA_EMAIL_DOMAINS'] ??
                   'test.tentura.local,qa.tentura.local,example.test')
               .split(',')
               .map((domain) => domain.trim().toLowerCase())
               .where((domain) => domain.isNotEmpty)
               .toList(),
       suppressTestDomainEmails =
           suppressTestDomainEmails ??
           _envIsTrue('EMAIL_SUPPRESS_TEST_DOMAINS'),
       unsubscribeSigningSecret =
           unsubscribeSigningSecret ?? _env['UNSUBSCRIBE_SIGNING_SECRET'] ?? '',
       genealogyNodeKeySecret =
           genealogyNodeKeySecret ?? _env['GENEALOGY_NODE_KEY_SECRET'] ?? '',
       contactMatchKeyRing = ContactMatchKeyRing.parse(
         contactMatchHmacKeys ?? _env[ContactMatchKeyRing.envName],
       ),
       emailNotifCooldown =
           emailNotifCooldown ??
           Duration(
             seconds: _envInt('EMAIL_NOTIF_COOLDOWN_SECONDS') ?? 1800,
           ),
       emailDigestHour = emailDigestHour ?? _envInt('EMAIL_DIGEST_HOUR') ?? 8,
       emailAuthTtl =
           emailAuthTtl ??
           Duration(
             seconds: _envInt('EMAIL_AUTH_TTL_SECONDS') ?? 900,
           ),
       emailAuthRateLimitWindow =
           emailAuthRateLimitWindow ??
           Duration(
             seconds: _envInt('EMAIL_AUTH_RATE_WINDOW_SECONDS') ?? 3600,
           ),
       emailAuthMaxPerEmail =
           emailAuthMaxPerEmail ?? _envInt('EMAIL_AUTH_MAX_PER_EMAIL') ?? 5,
       emailAuthMaxPerIp =
           emailAuthMaxPerIp ?? _envInt('EMAIL_AUTH_MAX_PER_IP') ?? 20,
       emailAuthMaxPerInvite =
           emailAuthMaxPerInvite ?? _envInt('EMAIL_AUTH_MAX_PER_INVITE') ?? 10,
       beaconCreateRateWindow =
           beaconCreateRateWindow ??
           Duration(
             seconds: _envInt('BEACON_CREATE_RATE_WINDOW_SECONDS') ?? 3600,
           ),
       beaconCreateMaxPerUser =
           beaconCreateMaxPerUser ??
           _envInt('BEACON_CREATE_MAX_PER_USER') ??
           30,
       blockRateLimitPerDay =
           blockRateLimitPerDay ?? _envInt('BLOCK_RATE_LIMIT_PER_DAY') ?? 50,
       blockCascadeMaxDepth =
           blockCascadeMaxDepth ?? _envInt('BLOCK_CASCADE_MAX_DEPTH') ?? 6,
       blockCascadeMaxRows =
           blockCascadeMaxRows ?? _envInt('BLOCK_CASCADE_MAX_ROWS') ?? 5000,
       blockCascadeBatchSize =
           blockCascadeBatchSize ?? _envInt('BLOCK_CASCADE_BATCH_SIZE') ?? 500,
       blockReleaseSweepInterval =
           blockReleaseSweepInterval ??
           _parseEnvDuration(_env['BLOCK_RELEASE_SWEEP_INTERVAL']) ??
           const Duration(hours: 6),
       roomMessageRateWindow =
           roomMessageRateWindow ??
           Duration(
             seconds: _envInt('ROOM_MESSAGE_RATE_WINDOW_SECONDS') ?? 60,
           ),
       roomMessageMaxPerUser =
           roomMessageMaxPerUser ?? _envInt('ROOM_MESSAGE_MAX_PER_USER') ?? 30,
       factEditRateWindow =
           factEditRateWindow ??
           Duration(
             seconds: _envInt('FACT_EDIT_RATE_WINDOW') ?? 60,
           ),
       factEditRateMax = factEditRateMax ?? _envInt('FACT_EDIT_RATE_MAX') ?? 20,
       factCopyRateMax = factCopyRateMax ?? _envInt('FACT_COPY_RATE_MAX') ?? 60,
       factSearchRateMax =
           factSearchRateMax ?? _envInt('FACT_SEARCH_RATE_MAX') ?? 30,
       planEnabled = planEnabled ?? _env['PLAN_ENABLED'] != 'false',
       uploadDailyCapBytes =
           uploadDailyCapBytes ??
           (_envInt('UPLOAD_DAILY_CAP_MB') ?? 200) * 1024 * 1024,
       publicKey = EdDSAPublicKey.fromPEM(
         (publicKey ?? _env['JWT_PUBLIC_PEM'] ?? kJwtPublicKey).replaceAll(
           r'\n',
           '\n',
         ),
       ),
       privateKey = EdDSAPrivateKey.fromPEM(
         (privateKey ?? _env['JWT_PRIVATE_PEM'] ?? kJwtPrivateKey).replaceAll(
           r'\n',
           '\n',
         ),
       ),

       // Web server
       bindAddress = bindAddress ?? _env['HOST'] ?? '0.0.0.0',
       listenWebPort = listenWebPort ?? _envInt('PORT') ?? 2080,
       realtimeActorEchoEnabled =
           realtimeActorEchoEnabled ??
           resolveRealtimeActorEchoEnabled(
             _env['REALTIME_ACTOR_ECHO_ENABLED'],
           ),
       constellationDbRefreshShare =
           constellationDbRefreshShare ??
           _envDouble('CONSTELLATION_DB_REFRESH_SHARE') ??
           0.3,
       constellationDbMaxConcurrent = max(
         1,
         constellationDbMaxConcurrent ??
             _envInt('CONSTELLATION_DB_MAX_CONCURRENT') ??
             2,
       ),
       constellationFieldBroadcastWindow =
           constellationFieldBroadcastWindow ??
           Duration(
             seconds:
                 _envInt('CONSTELLATION_FIELD_BROADCAST_WINDOW_SECONDS') ?? 30,
           ),
       attentionV1ShadowEnabled =
           attentionV1ShadowEnabled ??
           resolveAttentionV1ShadowEnabled(_env['ATTENTION_V1_SHADOW_ENABLED']),
       minClientVersion =
           minClientVersion ??
           _nonEmptyEnv(_env['MIN_CLIENT_VERSION']) ??
           kDefaultMinClientVersion,

       // Postgres
       pgHost = pgHost ?? _env['POSTGRES_HOST'] ?? 'postgres',
       pgPort = pgPort ?? _envInt('POSTGRES_PORT') ?? 5432,
       pgDatabase = pgDatabase ?? _env['POSTGRES_DBNAME'] ?? 'postgres',
       pgUsername = pgUsername ?? _env['POSTGRES_USERNAME'] ?? 'postgres',
       pgPassword = pgPassword ?? _env['POSTGRES_PASSWORD'] ?? 'password',
       // The pool will not hand out a connection past this age (or
       // maxSessionUse) to a new lease; a lease, and so a transaction, never
       // changes connection mid-way. Package default 12h.
       pgMaxConnectionAge =
           maxConnectionAge ?? _envInt('POSTGRES_MAXCONNAGE') ?? 43200,
       // Each main scope leases one connection and private Drift executor.
       pgMaxConnectionCount =
           maxConnectionCount ?? _envInt('POSTGRES_MAXCONN') ?? 4,
       pgStatementTimeoutMs =
           pgStatementTimeoutMs ??
           _envInt('POSTGRES_STATEMENT_TIMEOUT_MS') ??
           30000,

       // Task Worker
       taskOnEmptyDelay =
           taskOnEmptyDelay ?? Duration(seconds: _envInt('TASK_DELAY') ?? 1),

       // S3 storage
       kS3AccessKey = kS3AccessKey ?? _env['S3_ACCESS_KEY'] ?? '',
       kS3SecretKey = kS3SecretKey ?? _env['S3_SECRET_KEY'] ?? '',
       kS3Endpoint = kS3Endpoint ?? _env['S3_ENDPOINT'] ?? '',
       kS3Bucket = kS3Bucket ?? _env['S3_BUCKET'] ?? '',
       kS3PathStyle = kS3PathStyle ?? _envIsTrue('S3_PATH_STYLE'),
       kS3UseSSL =
           kS3UseSSL ??
           _inferS3UseSsl(
             _env['S3_USE_SSL'],
             kS3Endpoint ?? _env['S3_ENDPOINT'] ?? '',
           ),

       // Meritrank service
       meritrankCalculateTimeout =
           meritrankCalculateTimeout ??
           Duration(
             minutes: _envInt('MR_CALCULATE_TIMEOUT') ?? 10,
           ),
       meritrankWalksCacheSize =
           meritrankWalksCacheSize ??
           _envInt('MERITRANK_WALKS_CACHE_SIZE') ??
           300,
       meritrankSnapshotsMb =
           meritrankSnapshotsMb ?? _envInt('MERITRANK_SNAPSHOTS_MB') ?? 256,
       forwardNoEffectCount =
           forwardNoEffectCount ?? _envDouble('FORWARD_NO_EFFECT_COUNT') ?? 1.0,
       forwardMinOpportunity =
           forwardMinOpportunity ??
           Duration(
             hours: _envInt('FORWARD_MIN_OPPORTUNITY_HOURS') ?? 24,
           ),
       trustSweepInterval =
           trustSweepInterval ??
           Duration(
             hours: _envInt('TRUST_SWEEP_INTERVAL_HOURS') ?? 24,
           ),
       trustSweepRetry =
           trustSweepRetry ??
           Duration(
             minutes: _envInt('TRUST_SWEEP_RETRY_MINUTES') ?? 15,
           ),
       trustSweepBatchSize =
           trustSweepBatchSize ?? _envInt('TRUST_SWEEP_BATCH_SIZE') ?? 200,
       trustSweepTimeBudget =
           trustSweepTimeBudget ??
           Duration(
             minutes: _envInt('TRUST_SWEEP_TIME_BUDGET_MINUTES') ?? 5,
           ),
       contactResolutionBatchSize =
           contactResolutionBatchSize ??
           _envInt('CONTACT_RESOLUTION_BATCH_SIZE') ??
           25,
       contactResolutionRunRowBudget =
           contactResolutionRunRowBudget ??
           _envInt('CONTACT_RESOLUTION_RUN_ROW_BUDGET') ??
           5000,
       contactResolutionRunTimeBudget =
           contactResolutionRunTimeBudget ??
           Duration(
             seconds:
                 _envInt('CONTACT_RESOLUTION_RUN_TIME_BUDGET_SECONDS') ?? 60,
           ),
       contactResolutionSweepInterval =
           contactResolutionSweepInterval ??
           Duration(
             minutes:
                 _envInt('CONTACT_RESOLUTION_SWEEP_INTERVAL_MINUTES') ?? 10,
           ),
       trustBudRouteCreditEnabled =
           trustBudRouteCreditEnabled ??
           _env['TRUST_BUD_ROUTE_CREDIT_ENABLED']?.trim().toLowerCase() !=
               'false',

       chatStatusOfflineAfterDelay =
           chatStatusOfflineAfterDelay ??
           Duration(
             seconds: _envInt('CHAT_OFFLINE_DELAY') ?? kUserOfflineAfterSeconds,
           ),

       // Firebase
       fbAppId = fbAppId ?? _env['FB_APP_ID'] ?? '',
       fbApiKey = fbApiKey ?? _env['FB_API_KEY'] ?? '',
       fbSenderId = fbSenderId ?? _env['FB_SENDER_ID'] ?? '',
       fbProjectId = fbProjectId ?? _env['FB_PROJECT_ID'] ?? '',
       fbAuthDomain = fbAuthDomain ?? _env['FB_AUTH_DOMAIN'] ?? '',
       fbStorageBucket = fbStorageBucket ?? _env['FB_STORAGE_BUCKET'] ?? '',
       fbClientEmail = fbClientEmail ?? _env['FB_CLIENT_EMAIL'] ?? '',
       fbAccessTokenExpiresIn =
           fbAccessTokenExpiresIn ?? const Duration(hours: 1),
       fbPrivateKey = fbPrivateKey ?? _env['FB_PRIVATE_KEY'] ?? '',
       fbClientId = fbClientId ?? _env['FB_CLIENT_ID'] ?? '',

       // Sentry
       sentryDsn = sentryDsn ?? _env['SERVER_SENTRY_DSN'] ?? '',
       sentryRelease = sentryRelease ?? _env['SENTRY_RELEASE'] ?? '',
       sentryDist = sentryDist ?? _env['SENTRY_DIST'] ?? '',
       sentryTracesSampleRate =
           sentryTracesSampleRate ??
           _envDouble('SENTRY_TRACES_SAMPLE_RATE') ??
           0.1
  //
  {
    if (environment == Environment.dev || environment == Environment.prod) {
      _assertServingUrls(
        serverName: kServerName.isNotEmpty ? kServerName : serverUri.toString(),
        imageServer: kImageServer.isNotEmpty
            ? kImageServer
            : serverUri.toString(),
        googleClientId: this.googleClientId,
        googleClientSecret: this.googleClientSecret,
      );
      _assertTelegramLoginPair(
        clientId: this.telegramLoginClientId,
        clientSecret: this.telegramLoginClientSecret,
      );
      final envJwtPrivate = _env['JWT_PRIVATE_PEM']?.trim();
      final envJwtPublic = _env['JWT_PUBLIC_PEM']?.trim();
      if (envJwtPrivate != null &&
          envJwtPrivate.isNotEmpty &&
          envJwtPublic != null &&
          envJwtPublic.isNotEmpty) {
        _assertJwtKeys();
      }
    }
    _printEnvInfo();
    Logger.root.level =
        logLevel ??
        Level.LEVELS.firstWhere(
          (e) => e.name == _env['LOG_LEVEL']?.toUpperCase(),
          orElse: () => Level.INFO,
        );
  }

  Env.dev({double? constellationDbRefreshShare})
    : this(
        constellationDbRefreshShare: constellationDbRefreshShare,
        serverUri: kServerName.isEmpty
            ? Uri.parse('http://localhost:2080')
            : null,
        environment: Environment.dev,
        isDebugModeOn: true,
        logLevel: Level.ALL,
        workersCount: 1,
        printEnv: true,
      );

  Env.prod()
    : this(
        environment: Environment.prod,
      );

  Env.test()
    : this(
        environment: Environment.test,
        isDebugModeOn: true,
        logLevel: Level.ALL,
        workersCount: 1,
        printEnv: true,
      );

  // Common
  final bool isDebugModeOn;

  final String environment;

  final bool printEnv;

  final Uri serverUri;

  final List<IpNetwork> trustedProxyCidrs;

  final int workersCount;

  late final isolatesCount = isDebugModeOn ? 1 : workersCount;

  /// While false `constellationActivity` answers no events and reads nothing.
  final bool fieldActivityEnabled;

  // Search by meaning
  /// While false nothing of the native encoder is loaded or started.
  final bool semanticSearchEnabled;

  /// How long one query may wait for its vector.
  final Duration semanticSearchTimeout;

  /// The operator's bearer token for `/health/semantic`. Empty: no such route.
  final String semanticHealthToken;

  /// How long a text that the encoder failed on waits for its second attempt.
  final Duration searchIndexRetryDelay;

  /// Path of the native encoder's shared library.
  final String encoderLibrary;

  /// Directory of the mounted model bundle.
  final String encoderDirectory;

  // Auth
  final bool isNeedInvite;

  final Duration jwtExpiresIn;

  /// Maximum age of an access JWT's cached session and credential checks.
  late final authRevocationCacheTtl = environment == Environment.test
      ? Duration.zero
      : Duration(
          seconds: (_envInt('AUTH_REVOCATION_CACHE_TTL_SECONDS') ?? 30).clamp(
            0,
            30,
          ),
        );

  final Duration sessionExpiresIn;

  final Duration invitationTTL;

  final EdDSAPublicKey publicKey;

  final EdDSAPrivateKey privateKey;

  /// Public web origin (`SERVER_NAME` env var): OAuth callbacks, invite preview CORS, OG URLs.
  final String publicOrigin;

  /// Google OAuth client id; empty disables `/api/auth/google/start`.
  final String googleClientId;

  final String googleClientSecret;

  /// Google iOS OAuth client id. Native iOS `google_sign_in` mints id tokens
  /// whose `aud` is this client (not the web client), so it joins the verify
  /// `aud` allow-list. Empty disables the iOS audience.
  final String googleIosClientId;

  /// Telegram OpenID Connect client id; empty (with the secret) turns Telegram
  /// login off.
  final String telegramLoginClientId;

  final String telegramLoginClientSecret;

  /// When true, Google OAuth start/callback return HTML that warms WASM assets.
  final bool oauthPreloadEnabled;
  final bool agentApiEnabled;
  final bool devMcpEnabled;
  final String _devMcpToken;
  final String agentTermsVersion;

  final String resendApiKey;

  final String resendFromEmail;

  /// Inbox for profile-deletion and complaint notifications (`COMPLAINT_EMAIL`).
  final String complaintEmail;

  /// Dev-only magic-link delivery sink (`EMAIL_DEBUG_SINK_DIR`): when set, the
  /// server writes verify URLs to `<dir>/<sanitized-email>.json` instead of
  /// sending via Resend, so local and automated flows can read the link from
  /// disk. NEVER set in production — it bypasses real email delivery entirely.
  final String emailDebugSinkDir;

  /// When true (dev/staging only), exposes `/_qa/latest-email`,
  /// `POST /_qa/send-fcm`, and captures magic links for [qaEmailDomains]
  /// without Resend.
  final bool qaAuthEnabled;

  /// Shared secret for development/staging-only QA HTTP endpoints.
  final String qaAuthToken;

  /// When true (dev/staging only), exposes `POST /api/v2/auth/email/test-login`
  /// for allowlisted QA email domains — immediate sign-in without magic link.
  final bool qaSimpleLoginMode;

  /// Domains accepted by the QA email-sink endpoint.
  final List<String> qaEmailDomains;

  /// When true (`EMAIL_SUPPRESS_TEST_DOMAINS`), no email is sent to a
  /// test-class address ([isTestClassEmail]): QA accounts would otherwise trip
  /// the provider's sending limits. Off by default so local development keeps
  /// its usual delivery path.
  final bool suppressTestDomainEmails;

  /// HMAC secret for one-click email unsubscribe tokens.
  final String unsubscribeSigningSecret;

  /// HMAC secret for opaque invite-genealogy node keys. Falls back to
  /// [unsubscribeSigningSecret] when unset (see `InviteGenealogyNodeKey`).
  final String genealogyNodeKeySecret;

  final ContactMatchKeyRing contactMatchKeyRing;

  /// Minimum gap between immediate notification emails per recipient+category.
  final Duration emailNotifCooldown;

  /// Local hour-of-day (0–23) at which the daily/weekly digest is sent.
  final int emailDigestHour;

  final Duration emailAuthTtl;

  final Duration emailAuthRateLimitWindow;

  final int emailAuthMaxPerEmail;

  final int emailAuthMaxPerIp;

  final int emailAuthMaxPerInvite;

  /// Sliding window for beacon-creation spam control (per author).
  final Duration beaconCreateRateWindow;

  /// Max beacons one author may create within [beaconCreateRateWindow].
  final int beaconCreateMaxPerUser;

  /// Max direct blocks one user may issue within a trailing 24h window.
  final int blockRateLimitPerDay;

  /// Max invite-tree depth for cascade candidate queries (`block_cascade_candidates`).
  final int blockCascadeMaxDepth;

  /// Max inherited rows materialized per cascade intent before `cascade_status = 3`.
  final int blockCascadeMaxRows;

  /// Rows inserted per `materializeCascadeBatch` call during cascade materialization.
  final int blockCascadeBatchSize;

  /// Minimum interval between release-sweep passes (§6.7 probation drain).
  final Duration blockReleaseSweepInterval;

  /// Sliding window for room-message spam control (per author).
  final Duration roomMessageRateWindow;

  /// Max room messages one author may post within [roomMessageRateWindow].
  final int roomMessageMaxPerUser;

  /// Sliding window (seconds via `FACT_EDIT_RATE_WINDOW`) for fact-card
  /// edit/restore rate limiting (per actor).
  final Duration factEditRateWindow;

  /// Max fact-card edits/restores one actor may make within
  /// [factEditRateWindow] (`FACT_EDIT_RATE_MAX`).
  final int factEditRateMax;

  /// Max fact copies one actor may make within [factEditRateWindow]
  /// (`FACT_COPY_RATE_MAX`). Copy revisions do not count toward
  /// [factEditRateMax].
  final int factCopyRateMax;

  /// Max fact searches one user may make within [factEditRateWindow]
  /// (`FACT_SEARCH_RATE_MAX`).
  final int factSearchRateMax;

  /// Request plan («либретто», #220) kill switch: `PLAN_ENABLED=false` turns
  /// off plan writes, the step sweep and plan copy on fork. On by default.
  final bool planEnabled;

  /// Max total bytes (images + file attachments) one user may upload per UTC
  /// day. Configured in MB via `UPLOAD_DAILY_CAP_MB` (default 200MB).
  final int uploadDailyCapBytes;

  static const kDefaultQaCaptureDir = '/tmp/tentura-qa-email-capture';

  bool get isEmailAuthConfigured =>
      (resendApiKey.isNotEmpty && resendFromEmail.isNotEmpty) ||
      emailDebugSinkDir.isNotEmpty ||
      isQaAuthEnabled;

  /// Bearer for the developer MCP route, if it is safe to register it.
  String? get devMcpBearer =>
      devMcpEnabled &&
          environment == Environment.dev &&
          _devMcpToken.length >= 32
      ? _devMcpToken
      : null;

  bool get isQaAuthEnabled =>
      environment != Environment.prod &&
      qaAuthEnabled &&
      qaAuthToken.isNotEmpty;

  bool get isQaSimpleLoginEnabled =>
      environment != Environment.prod && qaSimpleLoginMode;

  /// Directory used by `/_qa/latest-email` and QA-domain magic-link capture.
  String get qaEmailCaptureDir =>
      emailDebugSinkDir.isNotEmpty ? emailDebugSinkDir : kDefaultQaCaptureDir;

  bool isQaEmailDomain(String normalizedEmail) {
    final parts = normalizedEmail.split('@');
    if (parts.length != 2) {
      return false;
    }
    final domain = parts[1];
    return domain.isNotEmpty && qaEmailDomains.contains(domain);
  }

  /// Reserved names (RFC 2606 / RFC 6761, plus mDNS `.local`) that never
  /// reach a real mailbox.
  static const kTestClassEmailTlds = [
    'test',
    'example',
    'invalid',
    'localhost',
    'local',
  ];

  static const kTestClassEmailDomains = [
    'example.com',
    'example.net',
    'example.org',
  ];

  /// A QA domain, a reserved test TLD, or an `example.*` domain (and their
  /// subdomains).
  bool isTestClassEmail(String email) {
    final at = email.lastIndexOf('@');
    if (at < 0) return false;
    final domain = email.substring(at + 1).trim().toLowerCase();
    if (domain.isEmpty) return false;
    bool within(String zone) => domain == zone || domain.endsWith('.$zone');
    return qaEmailDomains.any(within) ||
        kTestClassEmailDomains.any(within) ||
        kTestClassEmailTlds.contains(domain.split('.').last);
  }

  // Web server
  final String bindAddress;

  final int listenWebPort;

  /// Defaults on for cross-device convergence; false is a compatibility gate.
  final bool realtimeActorEchoEnabled;

  /// Coalescing interval for payload-free global constellation field hints.
  final Duration constellationFieldBroadcastWindow;

  /// Upper bound on constellation DB jobs (field reads, anchor applies) one
  /// isolate runs at once. Admission also never exceeds the pool's effective
  /// lanes; this cap keeps a large pool from silently lifting the gate.
  final int constellationDbMaxConcurrent;

  /// Share of constellation DB admissions reserved for refresh (ANCHORS/FULL)
  /// work while interactive writes are waiting.
  final double constellationDbRefreshShare;

  /// QA-only T-07 parity telemetry. It has no product behavior effect.
  final bool attentionV1ShadowEnabled;

  /// Minimum Tentura client semver required; `0.0.0` disables the check.
  final String minClientVersion;

  // Task Worker
  final Duration taskOnEmptyDelay;

  // S3 settings
  final String kS3AccessKey;

  final String kS3SecretKey;

  /// Hostname, or `host:port` (e.g. `localhost:9000`). Parsed into host + port for the MinIO client.
  final String kS3Endpoint;

  final String kS3Bucket;

  /// Path-style URLs (e.g. MinIO at localhost). Virtual-hosted style for S3/Spaces.
  final bool kS3PathStyle;

  /// HTTPS for the S3 API (`S3_USE_SSL=true` / `false`). If unset: TLS on for
  /// `*.digitaloceanspaces.com` and `*.amazonaws.com`, else HTTP (local MinIO).
  final bool kS3UseSSL;

  /// Use an owner-only ACL by default. `omit`, `none`, or `false` omit the
  /// header for providers that enforce privacy at bucket level.
  late final String? kS3PutObjectAclValue = _putObjectAclFromEnv(
    _env['S3_OBJECT_ACL'],
  );

  late final kIsRemoteStorageEnabled =
      kS3Endpoint.isNotEmpty &&
      kS3Bucket.isNotEmpty &&
      kS3AccessKey.isNotEmpty &&
      kS3SecretKey.isNotEmpty;

  // Postgres
  final String pgHost;

  final int pgPort;

  final String pgDatabase;

  final String pgUsername;

  final String pgPassword;

  final int pgMaxConnectionAge;

  final int pgMaxConnectionCount;

  /// Per-statement bound for request-path connections (0 disables). Applied
  /// only through [pgPoolSettings]; migrations and the task worker use
  /// [pgEndpointSettings] and stay unbounded.
  final int pgStatementTimeoutMs;

  final pgEndpointSettings = const ConnectionSettings(
    sslMode: SslMode.disable,
  );

  late final pgPoolSettings = PoolSettings(
    maxConnectionAge: Duration(seconds: pgMaxConnectionAge),
    maxConnectionCount: max(1, pgMaxConnectionCount),
    maxSessionUse: Duration(seconds: pgMaxConnectionAge),
    // A request waits for the pool behind whatever statement holds it, so the
    // wait must outlast that statement's bound. With the package's 15 s
    // default, a 15–30 s statement failed every transaction queued behind it
    // with "Failed to acquire pool lock".
    connectTimeout: pgStatementTimeoutMs > 0
        ? Duration(milliseconds: pgStatementTimeoutMs) + _pgPoolWaitMargin
        : null,
    sslMode: pgEndpointSettings.sslMode,
    onOpen: (connection) async {
      await connection.execute('SET statement_timeout = $pgStatementTimeoutMs');
    },
  );

  late final pgEndpoint = Endpoint(
    host: pgHost,
    port: pgPort,
    database: pgDatabase,
    username: pgUsername,
    password: pgPassword,
  );

  // Meritrank service
  final Duration meritrankCalculateTimeout;

  /// Mirrors the MeritRank service's `MERITRANK_WALKS_CACHE_SIZE` (0 means
  /// unlimited), so `/health` can compare it with the active readers.
  final int meritrankWalksCacheSize;

  /// Mirrors the MeritRank service's `MERITRANK_SNAPSHOTS_MB` (process-wide).
  final int meritrankSnapshotsMb;

  final double forwardNoEffectCount;

  final Duration forwardMinOpportunity;

  final Duration trustSweepInterval;

  final Duration trustSweepRetry;

  final int trustSweepBatchSize;

  final Duration trustSweepTimeBudget;

  /// Contact resolution sweep: rows per claim+record+project transaction.
  final int contactResolutionBatchSize;

  /// Rows one sweep run may resolve before a later run picks up the rest.
  final int contactResolutionRunRowBudget;

  /// A run starts no new chunk once this much time has elapsed.
  final Duration contactResolutionRunTimeBudget;

  /// Cadence of the contact resolution sweep.
  final Duration contactResolutionSweepInterval;

  /// Budding C7 kill switch (Arch §7): a helper admitted through an accepted
  /// Post invite credits their recorded Post arrival chain (approval and
  /// closure routing). On by default; `false` restores the pre-budding
  /// credit, which never crosses beacons.
  final bool trustBudRouteCreditEnabled;

  final Duration chatStatusOfflineAfterDelay;

  // Firebase
  final String fbAppId;

  final String fbApiKey;

  final String fbSenderId;

  final String fbProjectId;

  final String fbAuthDomain;

  final String fbStorageBucket;

  final String fbClientEmail;

  final String fbPrivateKey;

  final String fbClientId;

  final Duration fbAccessTokenExpiresIn;

  // Sentry
  final String sentryDsn;

  final String sentryRelease;

  final String sentryDist;

  final double sentryTracesSampleRate;

  bool get isSentryEnabled => sentryDsn.isNotEmpty;

  /// True when server-side FCM HTTP can authenticate and send
  /// (`FcmService.generateAccessToken` / `FcmService.sendFcmMessage`).
  bool get isFcmConfigured =>
      fbProjectId.trim().isNotEmpty &&
      fbClientEmail.trim().isNotEmpty &&
      fbPrivateKey.trim().isNotEmpty;

  /// Env var names missing for [isFcmConfigured] (empty when configured).
  List<String> get missingFcmServerCreds => [
    if (fbProjectId.trim().isEmpty) 'FB_PROJECT_ID',
    if (fbClientEmail.trim().isEmpty) 'FB_CLIENT_EMAIL',
    if (fbPrivateKey.trim().isEmpty) 'FB_PRIVATE_KEY',
  ];

  static void _assertServingUrls({
    required String serverName,
    required String imageServer,
    required String googleClientId,
    required String googleClientSecret,
  }) {
    void requireUrl(String name, String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) {
        throw StateError('$name is required (non-empty absolute http(s) URL).');
      }
      final uri = Uri.tryParse(trimmed);
      if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
        throw StateError('$name must be an absolute URL (got: $value).');
      }
      if (uri.scheme != 'http' && uri.scheme != 'https') {
        throw StateError('$name must use http or https (got: $value).');
      }
    }

    requireUrl('SERVER_NAME', serverName);
    requireUrl('IMAGE_SERVER', imageServer);

    if (googleClientId.isNotEmpty && googleClientSecret.trim().isEmpty) {
      throw StateError(
        'GOOGLE_CLIENT_SECRET is required when GOOGLE_CLIENT_ID is set.',
      );
    }
  }

  static void _assertTelegramLoginPair({
    required String clientId,
    required String clientSecret,
  }) {
    final hasId = clientId.trim().isNotEmpty;
    if (hasId == clientSecret.trim().isNotEmpty) return;
    final (missing, present) = hasId
        ? ('TELEGRAM_LOGIN_CLIENT_SECRET', 'TELEGRAM_LOGIN_CLIENT_ID')
        : ('TELEGRAM_LOGIN_CLIENT_ID', 'TELEGRAM_LOGIN_CLIENT_SECRET');
    throw StateError('$missing is required when $present is set.');
  }

  static void _assertJwtKeys() {
    final rawPrivate = _env['JWT_PRIVATE_PEM'];
    final rawPublic = _env['JWT_PUBLIC_PEM'];
    if (rawPrivate == null || rawPrivate.trim().isEmpty) {
      throw StateError('JWT_PRIVATE_PEM must be set in dev/prod environments.');
    }
    if (rawPublic == null || rawPublic.trim().isEmpty) {
      throw StateError('JWT_PUBLIC_PEM must be set in dev/prod environments.');
    }
    final normPrivate = rawPrivate.replaceAll(r'\n', '\n').trim();
    final normPublic = rawPublic.replaceAll(r'\n', '\n').trim();
    if (normPrivate == kJwtPrivateKey.trim() ||
        normPublic == kJwtPublicKey.trim()) {
      throw StateError(
        'JWT_PRIVATE_PEM / JWT_PUBLIC_PEM must not be the embedded test keys '
        'in dev/prod environments. Generate a local dev keypair with '
        './scripts/gen-dev-jwt.sh (then recreate Hasura), or run '
        './scripts/dev-up.sh.',
      );
    }
  }

  void _printEnvInfo() {
    if (printEnv) {
      print('Debug Mode: [$isDebugModeOn]');
      print('Need Invitation: [$isNeedInvite]');
      print('Invitation TTL: [${invitationTTL.inHours}]');
    }
  }

  static final _env = Platform.environment;

  /// [key] parsed as an int; null when unset or not an integer.
  static int? _envInt(String key) => int.tryParse(_env[key] ?? '');

  /// [key] parsed as a double; null when unset or not a number.
  static double? _envDouble(String key) => double.tryParse(_env[key] ?? '');

  /// Whether [key] is exactly `true`.
  static bool _envIsTrue(String key) => _env[key] == 'true';

  /// When [explicit] is non-empty, only the value `true` enables TLS.
  /// When unset or empty: TLS for known HTTPS-only S3 hosts; otherwise plain HTTP (MinIO).
  static bool _inferS3UseSsl(String? explicit, String endpoint) {
    final trimmed = explicit?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      return trimmed.toLowerCase() == 'true';
    }
    final e = endpoint.toLowerCase();
    if (e.contains('digitaloceanspaces.com') || e.contains('amazonaws.com')) {
      return true;
    }
    return false;
  }

  static String? _putObjectAclFromEnv(String? rawAcl) =>
      switch (rawAcl?.trim().toLowerCase()) {
        'omit' || 'none' || 'false' => null,
        'bucket-owner-read' => 'bucket-owner-read',
        'bucket-owner-full-control' => 'bucket-owner-full-control',
        _ => 'private',
      };

  // JWT

  ///
  /// This key needed for testing purposes only!
  /// You should not use this key on public server!
  /// Be sure if you set your own public key!
  ///
  static const kJwtPublicKey = '''
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEA2CmIb3Ho2eb6m8WIog6KiyzCY05sbyX04PiGlH5baDw=
-----END PUBLIC KEY-----
''';

  ///
  /// This key needed for testing purposes only!
  /// You should not use this key on public server!
  /// Be sure if you set your own private key!
  ///
  static const kJwtPrivateKey = '''
-----BEGIN PRIVATE KEY-----
MC4CAQAwBQYDK2VwBCIEIN3rCo3wCksyxX4qBYAC1vFr51kx/Od78QVrRLOV1orF
-----END PRIVATE KEY-----
''';
}
