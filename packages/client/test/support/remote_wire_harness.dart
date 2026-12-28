// A real `RemoteApiService` over the real Ferry link chain; only the HTTP
// transport is faked (via `http.runWithClient`). Repository wire tests use it
// to pin the variables each operation sends, the response mapping, and the
// typed exceptions the shared error link throws for server error codes.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/service/remote_api_client/credentials.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/env.dart';

typedef WireSent = ({String operationName, Map<String, dynamic> variables});

/// A GraphQL error carrying a numeric server exception [code].
Map<String, dynamic> wireCodeError(int code) => {
  'message': 'error $code',
  'extensions': {'code': code.toString()},
};

/// Runs [body] against a real [RemoteApiService] whose transport answers each
/// GraphQL operation (keyed by operation name) with [responses] `data`, or
/// with [errors] when the operation is listed there. Every request is
/// recorded in [sent].
/// [responseFor] can route by variables and delay individual HTTP responses
/// when a test needs to control concurrent requests' completion order.
/// [httpStatusFor] can fail a request before any GraphQL data is returned.
/// [requestPaths] and [requestHeaders] record where each request went and
/// with which headers, in the order of [sent].
/// [selectResponse] can restrict a fixture to the selections in the HTTP
/// request before it is serialized into the response.
/// [errorFor] can reject a read based on its variables or the test's current
/// server state, without coupling the fixture to an operation name. It may
/// also hold an error response until the test releases a synchronization gate.
/// [downloadFor] answers plain downloads, such as uploaded images. A multipart
/// upload is recorded in [sent] by its GraphQL part; the file is dropped.
Future<void> withRemoteWire(
  Map<String, Map<String, dynamic>> responses,
  List<WireSent> sent,
  Future<void> Function(RemoteApiService remote) body, {
  Map<String, Map<String, dynamic>> errors = const {},
  Future<Map<String, dynamic>> Function(WireSent request)? responseFor,
  FutureOr<Map<String, dynamic>?> Function(WireSent request)? errorFor,
  int Function(WireSent request)? httpStatusFor,
  Future<http.Response> Function(Uri uri)? downloadFor,
  String sessionSubject = 'Uviewer000001',
  List<String>? requestPaths,
  List<Map<String, String>>? requestHeaders,
  void Function(WireSent request, String document)? onOperation,
  bool useSeedAuth = false,
  void Function(Future<void> Function())? deferClose,
  Map<String, dynamic> Function(String query, Map<String, dynamic> data)?
  selectResponse,
}) => http.runWithClient(
  () async {
    final remote = RemoteApiService(
      const Env(),
      const WebSocketClientRealtimeSocketFactory(),
    );
    deferClose?.call(remote.close);
    try {
      if (useSeedAuth) {
        // Web cookie auth uses window.fetch directly, outside this HTTP mock.
        await remote.setAuth(
          seed: base64Encode(List.filled(32, 0)),
          authTokenFetcher: (_, _) async => Credentials(
            userId: 'Uviewer000001',
            accessToken: 'test-token',
            expiresAt: DateTime.timestamp().add(const Duration(hours: 1)),
          ),
        );
      } else {
        await remote.setSessionAuth();
      }
      await body(remote);
    } finally {
      if (deferClose == null) await remote.close();
    }
  },
  () => MockClient((request) async {
    if (request.url.path.endsWith('/session/access-token')) {
      return http.Response(
        jsonEncode({
          'subject': sessionSubject,
          'access_token': 'test-token',
          'expires_in': 3600,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (downloadFor != null && request.method == 'GET') {
      return downloadFor(request.url);
    }
    final json = jsonDecode(_graphQlPart(request)) as Map<String, dynamic>;
    final name = json['operationName'] as String;
    final wireRequest = (
      operationName: name,
      variables: ((json['variables'] as Map?) ?? const {})
          .cast<String, dynamic>(),
    );
    sent.add(wireRequest);
    onOperation?.call(wireRequest, json['query'] as String);
    requestPaths?.add(request.url.path);
    requestHeaders?.add(request.headers);
    final status = httpStatusFor?.call(wireRequest) ?? 200;
    if (status != 200) return http.Response('Service unavailable', status);
    final error = errors[name] ?? await errorFor?.call(wireRequest);
    final data = error != null
        ? null
        : responseFor == null
        ? responses[name]
        : await responseFor(wireRequest);
    return http.Response(
      jsonEncode(
        error != null
            ? {
                'data': null,
                'errors': [error],
              }
            : {
                'data': data == null || selectResponse == null
                    ? data
                    : selectResponse(json['query'] as String, data),
              },
      ),
      200,
      headers: {'content-type': 'application/json'},
    );
  }),
);

/// The GraphQL request itself: the whole body, or the `operations` field of a
/// multipart upload.
String _graphQlPart(http.Request request) {
  final type = request.headers['content-type'] ?? '';
  if (!type.startsWith('multipart/')) return request.body;
  return RegExp(
    r'name="operations"\r\n\r\n(.*?)\r\n--',
    dotAll: true,
  ).firstMatch(utf8.decode(request.bodyBytes, allowMalformed: true))!.group(1)!;
}
