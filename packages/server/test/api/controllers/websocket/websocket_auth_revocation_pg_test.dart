@Tags(['pg'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/auth_request_intent.dart';
import 'package:tentura_server/api/controllers/websocket_controller.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';

import '../../../support/access_jwt_pg_harness.dart';
import '../../../support/disposable_pg_target.dart';

const _frameTimeout = Duration(seconds: 5);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_WS_ACCESS_JWT_TEST_DB',
    defaultNamePrefix: 'tentura_test_ws_access_jwt',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Websocket bearer authentication', skip: skip, () {
    late AccessJwtPgHarness harness;
    late WebSocketController controller;
    late String url;

    setUpAll(() async {
      harness = await AccessJwtPgHarness.start(target);
      controller = getIt<WebSocketController>();
      final server = await shelf_io.serve(
        harness.api,
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => server.close(force: true));
      url = 'ws://127.0.0.1:${server.port}$kPathWebSocketEndpoint';
    });

    Future<void> expectRejected(String bearer) async {
      final invalid = await _signIn(
        url,
        'not-a-token',
        target.databaseEnv.minClientVersion,
      );
      expect(
        invalid,
        containsPair(
          'error',
          isA<String>().having(
            (message) => message,
            'message',
            isNotEmpty,
          ),
        ),
      );
      final reply = await _signIn(
        url,
        bearer,
        target.databaseEnv.minClientVersion,
      );
      expect(
        [
          reply,
          controller.getSessionsByUserId(AccessJwtPgHarness.accountId).length,
        ],
        [invalid, 0],
        reason:
            'Rejected sign-in sends the unverifiable-token error frame and registers no session',
      );
    }

    test('a removed credential prevents websocket sign-in', () async {
      final credential = await harness.addCredential();
      final issued = await harness.issue(credentialId: credential);
      await harness.deleteCredential(credential);
      final exchange = await harness.request(
        'POST',
        '/api/v2/session/access-token',
        cookie: issued.cookie,
      );
      expect(
        exchange.statusCode,
        200,
        reason: 'The session itself is still live',
      );

      await expectRejected(issued.jwt);
    });

    test(
      'logging out prevents websocket sign-in with the old bearer',
      () async {
        final issued = await harness.issue(
          credentialId: await harness.addCredential(),
        );
        await harness.logout(issued.cookie);

        await expectRejected(issued.jwt);
      },
    );
  });
}

Future<Map<String, Object?>> _signIn(
  String url,
  String token,
  String minVersion,
) async {
  final socket = await WebSocket.connect(url).timeout(_frameTimeout);
  addTearDown(() => socket.close().timeout(_frameTimeout));
  final frames = StreamIterator(
    socket.map((frame) => jsonDecode(frame as String) as Map<String, Object?>),
  );
  addTearDown(frames.cancel);
  socket.add(
    jsonEncode({
      'type': 'auth',
      'intent': AuthRequestIntent.cnameSignIn,
      'token': token,
      'client_version': minVersion,
    }),
  );
  expect(await frames.moveNext().timeout(_frameTimeout), isTrue);
  return frames.current;
}
