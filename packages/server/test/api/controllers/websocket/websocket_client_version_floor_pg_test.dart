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

const _previousRelease = '7.92.0';
const _previousReleases = [
  '7.77.0',
  '7.77.9',
  '7.78.3',
  '7.81.0',
  '7.82.2',
  '7.87.1',
  '7.87.2',
  '7.91.3',
  _previousRelease,
];
const _currentRelease = '7.93.0';
const _frameTimeout = Duration(seconds: 5);

enum _WireRegression { missingAnnouncement, missingClose, wrongCloseCode }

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

  const floorTestName =
      'WebSocket sign-in admits the supported release and announces the floor '
      'before closing older clients';
  test(floorTestName, () async {
    expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
    await _expectFloorSignIn(await _serveVersionEndpoint(target.databaseEnv));
  }, skip: skip);

  // The opt-in probes verify that the same assertions detect wire regressions.
  if (Platform.environment['TEST_WS_FLOOR_WIRE_REGRESSIONS'] == '1') {
    for (final regression in _WireRegression.values) {
      test('$floorTestName (${regression.name})', () async {
        expect(Platform.environment.containsKey('MIN_CLIENT_VERSION'), isFalse);
        final server = await _serveVersionEndpoint(target.databaseEnv);
        final endpoint = await _withWireRegression(server, regression);
        final firstRelease = _previousReleases.first;
        final failure = switch (regression) {
          _WireRegression.missingAnnouncement =>
            'Client $firstRelease should receive the floor before closing.',
          _WireRegression.missingClose =>
            'Client $firstRelease remained connected.',
          _WireRegression.wrongCloseCode => 'Client $firstRelease close code.',
        };
        await expectLater(
          _expectFloorSignIn(endpoint),
          throwsA(
            isA<TestFailure>().having(
              (error) => error.message,
              'message',
              contains(failure),
            ),
          ),
        );
      }, skip: skip);
    }
  }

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

Future<void> _expectFloorSignIn(
  ({String url, String token}) endpoint,
) async {
  final (_, supportedFrames) = await _signIn(endpoint, _currentRelease);
  expect(await supportedFrames.moveNext().timeout(_frameTimeout), isTrue);
  expect(supportedFrames.current, _signInSuccess);

  for (final version in _previousReleases) {
    final (socket, frames) = await _signIn(endpoint, version);
    expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
    expect(
      frames.current,
      allOf(
        containsPair('type', 'auth'),
        containsPair('intent', AuthRequestIntent.cnameSignIn),
        containsPair('result', 'upgrade_required'),
      ),
      reason: 'Client $version should receive an upgrade response.',
    );
    expect(
      await frames.moveNext().timeout(
        _frameTimeout,
        onTimeout: () => fail('Client $version did not receive the floor.'),
      ),
      isTrue,
      reason: 'Client $version should receive the floor before closing.',
    );
    expect(
      frames.current,
      {
        'type': 'pong',
        'min_client_version': _currentRelease,
      },
      reason: 'Client $version should receive the floor without a ping.',
    );
    expect(
      await frames.moveNext().timeout(
        _frameTimeout,
        onTimeout: () => fail('Client $version remained connected.'),
      ),
      isFalse,
      reason: 'Client $version should close after the floor announcement.',
    );
    expect(socket.closeCode, 4406, reason: 'Client $version close code.');
  }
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

Future<({String url, String token})> _withWireRegression(
  ({String url, String token}) endpoint,
  _WireRegression regression,
) async {
  final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => proxy.close(force: true));
  proxy.listen((request) async {
    final upstream = await WebSocket.connect(
      endpoint.url,
    ).timeout(_frameTimeout);
    final client = await WebSocketTransformer.upgrade(request);
    client.listen(upstream.add, onDone: () => unawaited(upstream.close()));
    upstream.listen(
      (frame) {
        if (regression == _WireRegression.missingAnnouncement &&
            (jsonDecode(frame as String) as Map<String, dynamic>)['type'] ==
                'pong') {
          return;
        }
        client.add(frame);
      },
      onDone: () {
        if (regression == _WireRegression.missingClose) return;
        final code = switch (upstream.closeCode) {
          null || 1005 || 1006 || 1015 => null,
          _ when regression == _WireRegression.wrongCloseCode => 1000,
          final code => code,
        };
        unawaited(client.close(code));
      },
    );
  });
  return (
    url: 'ws://127.0.0.1:${proxy.port}$kPathWebSocketEndpoint',
    token: endpoint.token,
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
