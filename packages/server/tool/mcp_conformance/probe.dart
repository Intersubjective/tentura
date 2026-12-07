import 'dart:convert';

import 'package:http/http.dart' as http;

/// HTTP requests and assertions shared by the standalone conformance check and
/// the PostgreSQL tests.
final class McpProbe {
  McpProbe(this.client, this.baseUrl);

  final http.Client client;
  final Uri baseUrl;

  Future<http.Response> post(
    String method, {
    String? token,
    String? origin,
    String? revision,
    Map<String, Object?>? params,
    Object? id = 'mcp-probe',
  }) => client.post(
    baseUrl.resolve('/mcp'),
    headers: {
      'content-type': 'application/json',
      'accept': 'application/json, text/event-stream',
      if (token != null) 'authorization': 'Bearer $token',
      'origin': ?origin,
      'mcp-protocol-version': ?revision,
      if (revision == '2026-07-28') 'mcp-method': method,
    },
    body: jsonEncode({
      'jsonrpc': '2.0',
      'id': ?id,
      'method': method,
      'params': ?params,
    }),
  );

  Future<void> expectUnauthorized(http.Response response) async {
    requireStatus(response, 401);
    const metadataPath = '/.well-known/oauth-protected-resource/mcp';
    final metadata = await client.get(baseUrl.resolve(metadataPath));
    requireStatus(metadata, 200);
    final document = jsonDecode(metadata.body) as Map<String, Object?>;
    final resource = Uri.parse(document['resource']! as String);
    final url = resource.resolve(metadataPath);
    final scopes = document['scopes_supported']! as List<Object?>;
    final challenge =
        'Bearer resource_metadata="$url", '
        'scope="${scopes.join(' ')}"';
    final actual = response.headers['www-authenticate'];
    if (actual != challenge) {
      throw StateError('Expected WWW-Authenticate $challenge, got $actual');
    }
    requireNoRpcResult(response);
  }

  Future<http.Response> sendInitialize(String token) => post(
    'initialize',
    token: token,
    params: const {
      'protocolVersion': '2025-11-25',
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'Tentura conformance', 'version': '1.0'},
    },
  );

  Future<void> initialize(String token) async {
    final response = await sendInitialize(token);
    final result = requireResult(response);
    if (result['protocolVersion'] != '2025-11-25') {
      throw StateError('Unexpected initialize result: $result');
    }
    if (response.headers.containsKey('mcp-session-id')) {
      throw StateError('initialize issued an Mcp-Session-Id');
    }
  }

  Future<void> discover(String token) async {
    final result = requireResult(
      await post(
        'server/discover',
        token: token,
        revision: '2026-07-28',
        params: const {
          '_meta': {
            'io.modelcontextprotocol/protocolVersion': '2026-07-28',
            'io.modelcontextprotocol/clientCapabilities': <String, Object?>{},
          },
        },
      ),
    );
    // https://modelcontextprotocol.io/specification/2026-07-28/server/discover
    final versions = result['supportedVersions'];
    if (result['resultType'] != 'complete' ||
        versions is! List<Object?> ||
        !versions.contains('2026-07-28') ||
        result['capabilities'] is! Map<String, Object?>) {
      throw StateError('Expected supported versions and capabilities: $result');
    }
  }

  Future<void> ping(String token, {String? origin}) async {
    final result = requireResult(
      await post('ping', token: token, origin: origin, revision: '2025-11-25'),
    );
    if (result.isNotEmpty) {
      throw StateError('Expected empty ping result: $result');
    }
  }
}

void requireStatus(http.Response response, int status) {
  if (response.statusCode != status) {
    throw StateError('Expected HTTP $status, got ${response.statusCode}');
  }
}

Map<String, Object?> requireResult(http.Response response) {
  requireStatus(response, 200);
  final body = jsonDecode(response.body) as Map<String, Object?>;
  final result = body['result'];
  if (body['jsonrpc'] != '2.0' ||
      body['id'] != 'mcp-probe' ||
      body.containsKey('error') ||
      result is! Map<String, Object?>) {
    throw StateError('Expected JSON-RPC result for mcp-probe, got $body');
  }
  return result;
}

void requireNoRpcResult(http.Response response) {
  Object? decoded;
  try {
    decoded = jsonDecode(response.body);
  } on FormatException {
    return;
  }
  if (decoded is Map<String, Object?> &&
      (decoded.containsKey('result') || decoded['jsonrpc'] == '2.0')) {
    throw StateError('Expected HTTP rejection before JSON-RPC dispatch');
  }
}
