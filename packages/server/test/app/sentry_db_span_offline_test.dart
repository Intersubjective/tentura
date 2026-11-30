import 'dart:io';

import 'package:test/test.dart';

import 'sentry_db_span_test.dart' as span_tests;

void main() {
  group('DB span assertions when the Sentry endpoint is unavailable', () {
    setUpAll(() async {
      final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(proxy.close);
      proxy.listen((connection) => connection.destroy());

      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = _DisconnectedProxyOverrides(proxy.port);
      addTearDown(() => HttpOverrides.global = previousOverrides);
    });

    // Run the existing assertions with a real connection failure if the
    // fixture reaches the network. An in-process Sentry transport bypasses it.
    span_tests.main();
  });
}

class _DisconnectedProxyOverrides extends HttpOverrides {
  _DisconnectedProxyOverrides(this.port);

  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (_) => 'PROXY 127.0.0.1:$port';
}
