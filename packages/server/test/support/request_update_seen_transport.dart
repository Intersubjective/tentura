// Production server fixture for the client receipt transport tests.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/env.dart';

import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart' show Fake;

import 'package:tentura_root/domain/entity/auth_request_intent.dart';

import 'package:tentura_server/api/controllers/websocket/path_handler/websocket_path_entity_changes.dart';
import 'package:tentura_server/api/controllers/websocket/session/qa_realtime_socket_gate.dart';
import 'package:tentura_server/api/controllers/websocket/session/websocket_session_handler_base.dart';
import 'package:tentura_server/domain/entity/user_presence_entity.dart';
import 'package:tentura_server/domain/port/beacon_room_co_participant_lookup_port.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/room_message_snapshot_lookup_port.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/user_presence_case.dart';

import 'disposable_pg_target.dart';
import 'post_lifecycle_receipt_fixture.dart';
import 'counted_receipt_fixture.dart';
import 'forward_request_receipt_fixture.dart';

const _beaconId = 'Bseenby000001';
// Socket authentication uses production-valid user ids.
const _authorId = 'Ua00000000001';
const _stewardId = 'Ua00000000002';
const _helperId = 'Ua00000000003';
const _otherHelperId = 'Ua00000000004';
const _outsiderId = 'Ua00000000005';

void _emit(Map<String, Object?> value) =>
    stdout.writeln('TENTURA_RECEIPT_TRANSPORT ${jsonEncode(value)}');

// The Posts phone widget test uses one author, three admitted peers (only
// one active in the room), one declined invitation, and three real replies.
Future<void> _seedPostWithParticipants(Connection writer) async {
  const post = 'Bweekend00001';
  const root = 'Mweekendroot1';
  await writer.execute('''
    INSERT INTO public.beacon
      (id, user_id, title, description, status, kind, forward_policy,
       is_discoverable, published_at, expires_at)
    VALUES ('$post', '$_authorId', '', '', 0, 1, 1, false,
            now(), now() + interval '1 day')
  ''');
  for (final (index, peer) in [
    _stewardId,
    _helperId,
    _otherHelperId,
    _outsiderId,
  ].indexed) {
    await writer.execute('''
      INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
      VALUES ('Fweekend0000$index', '$post', '$_authorId', '$peer')
    ''');
  }
  await writer.execute('''
    UPDATE public.beacon_forward_edge SET recipient_rejected = true
    WHERE beacon_id = '$post' AND recipient_id = '$_outsiderId'
  ''');
  await writer.execute('''
    INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
    VALUES ('$root', '$post', '$_authorId', 'Weekend walk'),
           ('Mweekendrep01', '$post', '$_stewardId', 'What time?'),
           ('Mweekendrep02', '$post', '$_authorId', 'At ten.'),
           ('Mweekendrep03', '$post', '$_stewardId', 'See you there.')
  ''');
  await writer.execute('''
    UPDATE public.beacon SET post_root_message_id = '$root' WHERE id = '$post'
  ''');
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_RECEIPT_TRANSPORT_TEST_DB',
    defaultNamePrefix: 'tentura_test_receipt_transport',
  );
  final activityTileFixture =
      Platform.environment['TENTURA_RECEIPT_ACTIVITY_TILE_FIXTURE'] == 'true';
  // The Activity stream ranks forward provenance through pgmer2.
  final session = await setUpDisposablePgWriter(
    target: target,
    createPgmer2Extension:
        activityTileFixture ||
        Platform.environment['TENTURA_RECEIPT_ACTIVITY_ROWS_FIXTURE'] == 'true',
  );
  Connection? listener;
  HttpServer? httpServer;
  StreamSubscription<String>? subscription;
  _Harness? fanout;
  try {
    final db = target.databaseEnv;
    await configureDependencies(
      Env(
        environment: Environment.dev,
        serverUri: Uri.parse('http://127.0.0.1:2080'),
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: db.pgHost,
        pgPort: db.pgPort,
        pgDatabase: db.pgDatabase,
        pgUsername: db.pgUsername,
        pgPassword: db.pgPassword,
        publicOrigin: 'http://127.0.0.1:2080',
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
      ),
    );
    await getIt.allReady(ignorePendingAsyncCreation: true);
    final writer = session.writer;
    for (final id in [
      _authorId,
      _stewardId,
      _helperId,
      _otherHelperId,
      _outsiderId,
    ]) {
      await writer.execute(
        Sql.named(
          'INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)',
        ),
        parameters: {'id': id, 'key': '$id-key'},
      );
    }
    await writer.execute(
      Sql.named(
        'INSERT INTO public.beacon (id, user_id, title, description, status) '
        "VALUES (@b, @a, 'Moving day', 'Needs help', 0)",
      ),
      parameters: {'b': _beaconId, 'a': _authorId},
    );
    await writer.execute(
      Sql.named(
        'INSERT INTO public.beacon_steward (beacon_id, user_id) VALUES (@b, @s)',
      ),
      parameters: {'b': _beaconId, 's': _stewardId},
    );
    for (final (id, role) in [
      (_helperId, 2),
      (_otherHelperId, 2),
      (_stewardId, 1),
    ]) {
      await writer.execute(
        Sql.named('''
INSERT INTO public.beacon_participant (
  id, beacon_id, user_id, role, status, room_access, created_at, updated_at
) VALUES (@p, @b, @u, @r, 0, 3, now(), now())
'''),
        parameters: {
          'p': 'P${id.substring(1)}',
          'b': _beaconId,
          'u': id,
          'r': role,
        },
      );
    }
    if (Platform.environment['TENTURA_POST_PARTICIPANTS_FIXTURE'] == 'true') {
      await _seedPostWithParticipants(writer);
    }
    final postFixture =
        Platform.environment['TENTURA_RECEIPT_POST_LIFECYCLE_FIXTURE'];
    if (postFixture != null) {
      await seedPostLifecycleReceipts(
        writer,
        closedOnly: postFixture == 'closedOnly',
        clearedClosed: postFixture == 'clearedClosed',
      );
    }
    if (activityTileFixture) {
      // A standalone connection update, not a grouped Request receipt or
      // an invite with its own specialized card.
      await writer.execute('''
INSERT INTO public.notification_outbox (
  id, account_id, category, kind, priority, title, body, action_url,
  dedup_key, source_event_key, destination_kind, access_policy, created_at,
  presentation_key, presentation_payload, target_entity_id
) VALUES (
  'loose-connection', 'Ua00000000001', 'connections', 'coordinationChanged',
  'normal', 'Lena Smit', 'Weekend repair group', '/attention',
  'loose-connection', 'loose-connection', 'profile', 'profile', now(),
  'mutual_connection_formed', '{"actorName":"Lena Smit"}', 'Ua00000000003'
)
''');
      // A forward gives the viewer read access, not responsibility for the
      // Request. The offer is an optional update for that viewer, not an
      // obligation to answer somebody else's offer.
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('Boffer0000001', '$_otherHelperId', 'Fix my bike', 'Wheel needs repair', 0)
''');
      await writer.execute('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id, created_at)
VALUES ('FEoffer000001', 'Boffer0000001', '$_otherHelperId', '$_authorId', now())
''');
      // Make this a watched Request rather than an unanswered pinned forward.
      await writer.execute('''
UPDATE public.inbox_item
SET status = 1
WHERE beacon_id = 'Boffer0000001' AND user_id = '$_authorId'
''');
      await writer.execute('''
INSERT INTO public.notification_outbox (
  id, account_id, category, kind, priority, title, body, action_url,
  dedup_key, source_event_key, beacon_id, actor_user_id, destination_kind,
  presentation_key, presentation_payload, suppression_class, access_policy,
  requires_action, created_at
) VALUES (
  'optional-offer', '$_authorId', 'coordination', 'helpOfferSubmitted',
  'normal', 'Anna Visser', 'Fix my bike', '/#/view?id=Boffer0000001',
  'optional-offer', 'optional-offer', 'Boffer0000001', '$_helperId', 'beacon',
  'help_offer_submitted',
  '{"eventType":"helpOfferSubmitted","actorName":"Anna Visser","beaconTitle":"Fix my bike"}',
  'standard', 'beacon_content', false, now()
)
''');
    }
    if (Platform.environment['TENTURA_RECEIPT_COUNTED_ROWS_FIXTURE'] ==
        'true') {
      await seedCountedReceipts(writer);
    }
    if (Platform.environment['TENTURA_RECEIPT_FORWARD_REQUEST_FIXTURE'] ==
        'true') {
      await seedForwardRequestHistory(writer);
    }
    if (Platform.environment['TENTURA_RECEIPT_ACTIVITY_ROWS_FIXTURE'] ==
        'true') {
      await seedActivityTombstoneAndPendingForward(writer);
    }
    if (Platform.environment['TENTURA_RECEIPT_LEFTOVER_FORWARD_FIXTURE'] ==
        'true') {
      await seedLeftoverForwardRequestHistory(writer);
    }
    if (Platform.environment['TENTURA_RECEIPT_COUNTED_SIBLING_FIXTURE'] ==
        'true') {
      await seedCountedReceipts(writer, siblings: true);
    }
    final schema = graphqlSchema;
    Future<Object?> execute(String viewer, Map<String, dynamic> body) =>
        schema.parseAndExecute(
          body['query'] as String,
          variableValues:
              (body['variables'] as Map?)?.cast<String, dynamic>() ?? const {},
          globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: viewer)},
        );
    await execute(_authorId, {
      'query': r'''
      mutation SetNextStep($b: String!, $t: String!, $r: Int!) {
        BeaconRoomNowLineUpdate(beaconId: $b, text: $t, baseRevision: $r) {
          currentLineRevision
        }
      }''',
      'variables': {'b': _beaconId, 't': 'Bring the ladder', 'r': 0},
    });

    final dependencies = _Dependencies();
    final handler = _Harness(Env.test(), dependencies);
    fanout = handler;
    for (final id in [
      _authorId,
      _stewardId,
      _helperId,
      _otherHelperId,
      _outsiderId,
    ]) {
      await dependencies.authenticate(handler, _TransportSession(id), id);
    }
    listener = await Connection.open(
      db.pgEndpoint,
      settings: db.pgEndpointSettings,
    );
    await listener.execute('LISTEN entity_changes');
    subscription = listener.channels['entity_changes'].listen((payload) {
      // No event envelope is manufactured here: PostgreSQL and the production
      // websocket fanout decide both payload and recipients.
      unawaited(
        handler.fanOutEntityChange(jsonDecode(payload) as Map<String, dynamic>),
      );
    });
    final done = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    httpServer = server;
    server.listen((request) async {
      try {
        if (request.uri.path == '/close') {
          request.response.write('{}');
          await request.response.close();
          done.complete();
          return;
        }
        if (request.uri.path == '/tombstone-dismissed-at') {
          // Raw row read, for tests that assert Postgres state directly.
          final rows = await writer.execute(
            Sql.named(
              'SELECT tombstone_dismissed_at, before_response_terminal_at, '
              'status, latest_forward_at FROM public.inbox_item '
              'WHERE user_id = @u AND beacon_id = @b',
            ),
            parameters: {
              'u': request.uri.queryParameters['viewer'],
              'b': request.uri.queryParameters['beacon'],
            },
          );
          String? iso(Object? v) => (v as DateTime?)?.toUtc().toIso8601String();
          request.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'found': rows.isNotEmpty,
                'dismissedAt': rows.isEmpty ? null : iso(rows.first[0]),
                'beforeResponseTerminalAt': rows.isEmpty
                    ? null
                    : iso(rows.first[1]),
                'status': rows.isEmpty ? null : rows.first[2],
                'latestForwardAt': rows.isEmpty ? null : iso(rows.first[3]),
              }),
            );
          return;
        }
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        final viewer = request.uri.queryParameters['viewer']!;
        final data = await execute(viewer, body);
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'data': data}));
      } on Object catch (error) {
        // Preserve the production GraphQL error payload, including the access
        // refusal. The transport adds only the ordinary GraphQL HTTP envelope.
        Object? details;
        try {
          details = jsonDecode(error.toString());
        } on Object {
          details = {'message': error.toString()};
        }
        request.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'data': null,
              'errors': [details],
            }),
          );
      } finally {
        await request.response.close();
      }
    });
    _emit({'ready': server.port});
    await done.future;
  } finally {
    await httpServer?.close(force: true);
    await subscription?.cancel();
    await listener?.close();
    fanout?.disposeEntityChanges();
    await getIt.reset();
    await tearDownDisposablePgWriter(session: session);
  }
}

final class _TransportSession extends WebSocketSession {
  _TransportSession(this.userId);
  final String userId;
  @override
  void send(Object? data) {
    if (data is! String) return;
    final frame = jsonDecode(data) as Map<String, dynamic>;
    if (frame['path'] != 'entity_changes') return;
    _emit({'viewer': userId, 'frame': frame});
  }
}

final class _Dependencies {
  _Dependencies() {
    final logger = Logger('ReceiptTransportTest');
    authCase = AuthCase(
      _UnusedUserRepository(),
      _UnusedInvitationRepository(),
      env: env,
      logger: logger,
    );
    userPresenceCase = UserPresenceCase(
      _FakePresenceRepository(),
      env: env,
      logger: logger,
    );
  }

  final env = Env.test();
  late final AuthCase authCase;
  late final UserPresenceCase userPresenceCase;
  final qaRealtimeSocketGate = QaRealtimeSocketGate();
  final friendshipLookup = _FakeFriendshipLookup();
  final coParticipantLookup = _FakeCoParticipantLookup();
  final roomMessageSnapshotLookup = _FakeSnapshotLookup();

  Future<void> authenticate(
    WebsocketSessionHandlerBase handler,
    WebSocketSession session,
    String userId,
  ) async {
    final token = authCase.issueAccessToken(userId).rawToken;
    await handler.onAuth(session, {
      'intent': AuthRequestIntent.cnameSignIn,
      'client_version': kDefaultMinClientVersion,
      'token': token,
    });
  }
}

final class _Harness extends WebsocketSessionHandlerBase
    with WebsocketPathEntityChanges {
  _Harness(Env env, _Dependencies dependencies)
    : super(
        env,
        Logger('ReceiptTransportFanout'),
        dependencies.authCase,
        dependencies.userPresenceCase,
        dependencies.friendshipLookup,
        dependencies.coParticipantLookup,
        dependencies.roomMessageSnapshotLookup,
        dependencies.qaRealtimeSocketGate,
      );
}

final class _UnusedUserRepository extends Fake implements UserRepositoryPort {}

final class _UnusedInvitationRepository extends Fake
    implements InvitationRepositoryPort {}

final class _FakePresenceRepository implements UserPresenceRepositoryPort {
  @override
  Future<UserPresenceEntity?> get(String userId) async => null;

  @override
  Future<void> update(
    String userId, {
    DateTime? lastSeenAt,
    DateTime? lastNotifiedAt,
    UserPresenceStatus? status,
  }) async {}
}

final class _FakeFriendshipLookup extends Fake
    implements VoteUserFriendshipLookupPort {}

final class _FakeCoParticipantLookup extends Fake
    implements BeaconRoomCoParticipantLookupPort {}

final class _FakeSnapshotLookup extends Fake
    implements RoomMessageSnapshotLookupPort {}
