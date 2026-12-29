import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Real production GraphQL + disposable PostgreSQL + production NOTIFY fanout
/// in a server-package process. This adapter neither stores receipts nor
/// manufactures entity-change envelopes.
final class ProductionReceiptTransport {
  ProductionReceiptTransport._(this._process);
  final Process _process;
  final _ready = Completer<int>();
  final _frames = StreamController<({String viewer, Object frame})>.broadcast();
  final _errors = StringBuffer();
  // Widget bindings replace the global HttpClient with a canned 400 client.
  // This fixture needs a real loopback connection to its server process.
  final _client = HttpOverrides.runWithHttpOverrides(
    HttpClient.new,
    _LoopbackHttpOverrides(),
  );
  late final int _port;
  late final StreamSubscription<String> _output;
  late final StreamSubscription<String> _stderr;
  Stream<({String viewer, Object frame})> get frames => _frames.stream;

  static Future<ProductionReceiptTransport> start({
    String serverFixture = 'test/support/request_update_seen_transport.dart',
    String? postLifecycleFixture,
    bool countedRowsFixture = false,
    bool countedSiblingFixture = false,
    bool forwardRequestFixture = false,
    bool leftoverForwardRequestFixture = false,
    bool activityRowsFixture = false,
    bool activityTileFixture = false,
    bool postParticipantsFixture = false,
  }) async {
    final process = await Process.start(
      'dart',
      ['run', serverFixture],
      workingDirectory: '../server',
      environment: {
        'TENTURA_RECEIPT_POST_LIFECYCLE_FIXTURE': ?postLifecycleFixture,
        if (countedRowsFixture) 'TENTURA_RECEIPT_COUNTED_ROWS_FIXTURE': 'true',
        if (forwardRequestFixture)
          'TENTURA_RECEIPT_FORWARD_REQUEST_FIXTURE': 'true',
        if (leftoverForwardRequestFixture)
          'TENTURA_RECEIPT_LEFTOVER_FORWARD_FIXTURE': 'true',
        if (activityRowsFixture)
          'TENTURA_RECEIPT_ACTIVITY_ROWS_FIXTURE': 'true',
        if (activityTileFixture)
          'TENTURA_RECEIPT_ACTIVITY_TILE_FIXTURE': 'true',
        if (postParticipantsFixture)
          'TENTURA_POST_PARTICIPANTS_FIXTURE': 'true',
        if (countedSiblingFixture)
          'TENTURA_RECEIPT_COUNTED_SIBLING_FIXTURE': 'true',
      },
    );
    final bridge = ProductionReceiptTransport._(process);
    bridge._output = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          const prefix = 'TENTURA_RECEIPT_TRANSPORT ';
          if (!line.startsWith(prefix)) return;
          final event =
              jsonDecode(line.substring(prefix.length)) as Map<String, dynamic>;
          if (event['ready'] case final int port) bridge._ready.complete(port);
          if (event case {
            'viewer': final String viewer,
            'frame': final Object frame,
          }) {
            bridge._frames.add((viewer: viewer, frame: frame));
          }
        });
    bridge._stderr = process.stderr
        .transform(utf8.decoder)
        .listen(bridge._errors.write);
    unawaited(
      process.exitCode.then((code) {
        if (!bridge._ready.isCompleted) {
          bridge._ready.completeError(
            StateError(
              'Production receipt server exited $code: ${bridge._errors}',
            ),
          );
        }
      }),
    );
    try {
      bridge._port = await bridge._ready.future.timeout(
        // Client-all contention can keep the receipt subprocess from emitting
        // ready until well past the old forty-five-second ceiling.
        const Duration(seconds: 120),
      );
      return bridge;
    } on Object {
      process.kill();
      await bridge._output.cancel();
      await bridge._stderr.cancel();
      bridge._client.close(force: true);
      await bridge._frames.close();
      rethrow;
    }
  }

  Future<http.Response> graphql(
    String viewer,
    Map<String, dynamic> body, {
    String path = '/graphql',
  }) async {
    final request = await _client.postUrl(
      Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: _port,
        path: path,
        queryParameters: {'viewer': viewer},
      ),
    );
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(body));
    final response = await request.close();
    return http.Response(
      await utf8.decoder.bind(response).join(),
      response.statusCode,
      headers: {'content-type': 'application/json'},
    );
  }

  /// The viewer's `inbox_item` row read straight from Postgres (timestamps are
  /// ISO strings, null when unset). Fails if the row does not exist.
  Future<Map<String, dynamic>> inboxItemRow(
    String viewer,
    String beaconId,
  ) async {
    final request = await _client.getUrl(
      Uri.parse(
        'http://127.0.0.1:$_port/tombstone-dismissed-at'
        '?viewer=$viewer&beacon=$beaconId',
      ),
    );
    final response = await request.close();
    final body =
        jsonDecode(await utf8.decoder.bind(response).join())
            as Map<String, dynamic>;
    if (body['found'] != true) {
      throw StateError('no inbox_item for $viewer/$beaconId');
    }
    return body;
  }

  Future<void> close() async {
    try {
      final request = await _client.postUrl(
        Uri.parse('http://127.0.0.1:$_port/close'),
      );
      final response = await request.close();
      await response.drain<void>();
      await _process.exitCode.timeout(const Duration(seconds: 10));
    } finally {
      _process.kill();
      _client.close(force: true);
      await _output.cancel();
      await _stderr.cancel();
      await _frames.close();
    }
  }
}

final class _LoopbackHttpOverrides extends HttpOverrides {}
