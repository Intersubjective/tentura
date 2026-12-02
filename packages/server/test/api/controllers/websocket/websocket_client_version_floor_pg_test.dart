@Tags(['pg'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';
import 'package:tentura_server/api/controllers/websocket/session/qa_realtime_socket_gate.dart';
import 'package:tentura_server/api/controllers/websocket_controller.dart';
import 'package:tentura_server/data/service/pg_notification_connection.dart';
import 'package:tentura_server/data/service/pg_notification_service.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/user_presence_case.dart';
import 'package:tentura_server/env.dart';

import '../../../support/disposable_pg_target.dart';
import 'websocket_realtime_protocol_test.mocks.dart';

const _previousRelease = '7.82.2';
const _previousReleases = [
  '7.77.0',
  '7.77.9',
  '7.78.3',
  '7.81.0',
  _previousRelease,
];
const _currentRelease = '7.83.0';
const _frameTimeout = Duration(seconds: 5);
final _signInSuccess = allOf(
  containsPair('type', 'auth'),
  containsPair('intent', AuthRequestIntent.cnameSignIn),
  containsPair('result', 'success'),
);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_WS_CLIENT_FLOOR_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_ws_client_floor',
  );
  final skip = await pgSkipReason(target);

  setUpAll(() async {
    final database = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: database));
  });

  test(
    'an authenticated ping announces the supported client release',
    () async {
      expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
      final pong = await _receiveVersionPong(target.databaseEnv);
      expect(
        pong,
        allOf(
          containsPair('type', 'pong'),
          containsPair('min_client_version', _currentRelease),
        ),
      );
    },
    skip: skip,
  );

  test(
    'the authenticated pong advertises a floor above older releases '
    'and no higher than the current release',
    () async {
      expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
      final pong = await _receiveVersionPong(target.databaseEnv);
      expect(pong, containsPair('type', 'pong'));
      final floor = pong['min_client_version'] as String;
      expect(
        {
          for (final version in [..._previousReleases, _currentRelease])
            version: _meetsFloor(version, floor),
        },
        {
          for (final version in _previousReleases) version: false,
          _currentRelease: true,
        },
        reason: 'The authenticated server announced min_client_version $floor.',
      );
    },
    skip: skip,
  );

  test(
    'websocket sign-in refuses clients below the default floor and admits '
    'the supported release',
    () async {
      expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
      final endpoint = await _serveVersionEndpoint(target.databaseEnv);
      final responses = <String, Object?>{};
      for (final version in [_currentRelease, ..._previousReleases]) {
        final (socket, frames) = await _signIn(endpoint, version);
        responses[version] = await frames.moveNext().timeout(_frameTimeout)
            ? frames.current
            : socket.closeCode;
      }

      final refused = allOf(
        isNot(_signInSuccess),
        anyOf(
          WebSocketStatus.policyViolation,
          allOf(
            containsPair('type', 'auth'),
            containsPair('intent', AuthRequestIntent.cnameSignIn),
            containsPair('result', isNot(equals('success'))),
          ),
          containsPair('error', isNotNull),
        ),
      );
      expect(responses, {
        _currentRelease: _signInSuccess,
        for (final version in _previousReleases) version: refused,
      });
    },
    skip: skip,
  );

  test(
    'legacy reconnect without a version receives the floor before closing',
    () async {
      final endpoint = await _serveVersionEndpoint(target.databaseEnv);
      final (socket, frames) = await _signIn(endpoint, null);
      expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
      expect(frames.current, containsPair('result', 'upgrade_required'));
      expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
      expect(frames.current, {
        'type': 'pong',
        'min_client_version': _currentRelease,
      });
      expect(await frames.moveNext().timeout(_frameTimeout), isFalse);
      expect(socket.closeCode, 4406);
    },
    skip: skip,
  );

  test(
    'legacy and supported tabs receive the appropriate WebSocket admission',
    () async {
      final endpoint = await _serveVersionEndpoint(target.databaseEnv);
      for (final version in [null, '7.78.3', _previousRelease]) {
        final (socket, frames) = await _signIn(endpoint, version);
        final client = version ?? 'no client_version';
        expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
        expect(
          frames.current,
          allOf(
            containsPair('type', 'auth'),
            containsPair('intent', AuthRequestIntent.cnameSignIn),
            containsPair('result', 'upgrade_required'),
          ),
          reason: client,
        );
        expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
        expect(frames.current, {
          'type': 'pong',
          'min_client_version': _currentRelease,
        }, reason: client);
        expect(await frames.moveNext().timeout(_frameTimeout), isFalse);
        expect(socket.closeCode, 4406, reason: client);
      }

      final (socket, frames) = await _signIn(endpoint, _currentRelease);
      expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
      expect(frames.current, _signInSuccess);
      socket.add(jsonEncode({'type': 'ping'}));
      expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
      expect(frames.current, {
        'type': 'pong',
        'min_client_version': _currentRelease,
      });
      expect(socket.closeCode, isNull);
    },
    skip: skip,
  );

  test(
    'websocket session errors send the internal error close frame',
    () async {
      final opened = Completer<WebSocketSession>();
      final endpoint = await _serveVersionEndpoint(
        target.databaseEnv,
        onOpen: opened.complete,
      );
      final (socket, frames) = await _signIn(endpoint, _currentRelease);
      expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
      expect(frames.current, _signInSuccess);

      final session = await opened.future.timeout(_frameTimeout);
      final errorHandler = session.onError;
      if (errorHandler == null) fail('Missing WebSocket error handler');
      await Future<void>.sync(
        () => errorHandler(session, StateError('test session error')),
      ).timeout(_frameTimeout);

      expect(await frames.moveNext().timeout(_frameTimeout), isFalse);
      expect(socket.closeCode, 4011);
      expect(socket.closeReason, 'Internal error');
    },
    skip: skip,
  );
}

Future<Map<String, dynamic>> _receiveVersionPong(Env env) async {
  final endpoint = await _serveVersionEndpoint(env);
  final (socket, frames) = await _signIn(endpoint, _currentRelease);
  expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
  expect(frames.current, _signInSuccess);

  socket.add(jsonEncode({'type': 'ping'}));
  expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
  return frames.current;
}

Future<({String url, String token})> _serveVersionEndpoint(
  Env env, {
  void Function(WebSocketSession)? onOpen,
}) async {
  final logger = Logger('WebsocketClientVersionFloorTest');
  final notifications = await PgNotificationService.create(
    env,
    const PostgresNotificationConnector(),
  );
  addTearDown(notifications.dispose);
  final auth = AuthCase(
    MockUserRepositoryPort(),
    MockInvitationRepositoryPort(),
    env: env,
    logger: logger,
  );
  final controller = WebSocketController(
    env,
    logger,
    auth,
    UserPresenceCase(
      MockUserPresenceRepositoryPort(),
      env: env,
      logger: logger,
    ),
    MockVoteUserFriendshipLookupPort(),
    MockBeaconRoomCoParticipantLookupPort(),
    MockRoomMessageSnapshotLookupPort(),
    QaRealtimeSocketGate(),
    notifications,
  );
  addTearDown(controller.dispose);
  final app = Router().plus
    ..get(kPathWebSocketEndpoint, () => controller.handler()..onOpen = onOpen);
  final server = await shelf_io.serve(
    app.call,
    InternetAddress.loopbackIPv4,
    0,
  );
  addTearDown(() => server.close(force: true));
  return (
    url: 'ws://127.0.0.1:${server.port}$kPathWebSocketEndpoint',
    token: auth.issueAccessToken('Uaaaaaaaaaaaa').rawToken,
  );
}

Future<(WebSocket, StreamIterator<Map<String, dynamic>>)> _signIn(
  ({String url, String token}) endpoint,
  String? version,
) async {
  final socket = await WebSocket.connect(endpoint.url).timeout(_frameTimeout);
  addTearDown(socket.close);
  final frames = StreamIterator(
    socket.map((frame) => jsonDecode(frame as String) as Map<String, dynamic>),
  );
  addTearDown(frames.cancel);
  socket.add(
    jsonEncode({
      'type': 'auth',
      'intent': AuthRequestIntent.cnameSignIn,
      'token': endpoint.token,
      'client_version': ?version,
    }),
  );
  return (socket, frames);
}

bool _meetsFloor(String version, String floor) {
  final clientParts = version.split('.').map(int.parse).toList();
  final floorParts = floor.split('.').map(int.parse).toList();
  for (var index = 0; index < clientParts.length; index++) {
    final comparison = clientParts[index].compareTo(floorParts[index]);
    if (comparison != 0) return comparison > 0;
  }
  return true;
}
