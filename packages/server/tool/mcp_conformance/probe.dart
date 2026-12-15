import 'dart:convert';

import 'package:http/http.dart' as http;

const legacyRevision = '2025-11-25';
const currentRevision = '2026-07-28';
const probeId = 'mcp-probe';

String _nameHeader(String name) =>
    name.codeUnits.every((unit) => unit >= 32 && unit < 127) &&
        !name.startsWith('=?base64?')
    ? name
    : '=?base64?${base64.encode(utf8.encode(name))}?=';

/// HTTP requests and assertions shared by the standalone conformance check and
/// the PostgreSQL tests.
final class McpProbe {
  McpProbe(this.client, this.baseUrl, {this.path = '/mcp'});

  final http.Client client;
  final Uri baseUrl;
  final String path;

  Future<http.Response> post(
    String method, {
    String? token,
    String? origin,
    String? revision,
    String? protocolVersionHeader,
    Map<String, Object?>? params,
    Object? id = probeId,
    String? methodHeader,
    String? nameHeader,
  }) => postBody(
    jsonEncode({
      'jsonrpc': '2.0',
      'id': ?id,
      'method': method,
      'params': ?params,
    }),
    token: token,
    origin: origin,
    revision: revision,
    protocolVersionHeader: protocolVersionHeader,
    method: methodHeader ?? method,
    name:
        nameHeader ??
        switch (params?[method == 'resources/read' ? 'uri' : 'name']) {
          final String value => value,
          _ => null,
        },
  );

  Future<http.Response> postBody(
    String body, {
    String? token,
    String? origin,
    String? revision,
    String? protocolVersionHeader,
    String? method,
    String? name,
  }) => client.post(
    baseUrl.resolve(path),
    headers: {
      'content-type': 'application/json',
      'accept': 'application/json, text/event-stream',
      if (token != null) 'authorization': 'Bearer $token',
      'origin': ?origin,
      'mcp-protocol-version': ?(protocolVersionHeader ?? revision),
      if (revision == currentRevision) ...{
        'mcp-method': ?method,
        if (name != null) 'mcp-name': _nameHeader(name),
      },
    },
    body: body,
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
      'protocolVersion': legacyRevision,
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'Tentura conformance', 'version': '1.0'},
    },
  );

  Future<void> initialize(String token) async {
    final response = await sendInitialize(token);
    final result = requireResult(response);
    if (result['protocolVersion'] != legacyRevision) {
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
        revision: currentRevision,
        params: const {
          '_meta': {
            'io.modelcontextprotocol/protocolVersion': currentRevision,
            'io.modelcontextprotocol/clientCapabilities': <String, Object?>{},
          },
        },
      ),
    );
    // https://modelcontextprotocol.io/specification/2026-07-28/server/discover
    final versions = result['supportedVersions'];
    if (result['resultType'] != 'complete' ||
        versions is! List<Object?> ||
        !versions.contains(currentRevision) ||
        result['capabilities'] is! Map<String, Object?>) {
      throw StateError('Expected supported versions and capabilities: $result');
    }
  }

  Future<void> ping(
    String token, {
    String? origin,
    String revision = legacyRevision,
  }) async {
    final result = requireResult(
      await post('ping', token: token, origin: origin, revision: revision),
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
  final body = _requireEnvelope(response, probeId);
  final result = body['result'];
  if (body.containsKey('error') || result is! Map<String, Object?>) {
    throw StateError('Expected JSON-RPC result for mcp-probe, got $body');
  }
  return result;
}

Map<String, Object?> _requireEnvelope(http.Response response, Object? id) {
  final decoded = jsonDecode(response.body);
  if (decoded is! Map<String, Object?> ||
      decoded['jsonrpc'] != '2.0' ||
      !decoded.containsKey('id') ||
      decoded['id'] != id) {
    throw StateError('Expected JSON-RPC response with id $id, got $decoded');
  }
  return decoded;
}

void requireRpcError(
  http.Response response,
  int code, {
  int status = 200,
  Object? id = probeId,
}) {
  requireStatus(response, status);
  final body = _requireEnvelope(response, id);
  final error = body['error'];
  if (body.containsKey('result') ||
      error is! Map<String, Object?> ||
      error['code'] != code) {
    throw StateError('Expected JSON-RPC error $code, got $body');
  }
}

void requireInsufficientScope(http.Response response, String missingScope) {
  requireStatus(response, 403);
  final challenge = response.headers['www-authenticate'] ?? '';
  final scope = RegExp(r',\s*scope="([^"]*)"').firstMatch(challenge)?.group(1);
  if (!challenge.startsWith('Bearer error="insufficient_scope"') ||
      scope?.split(' ').contains(missingScope) != true) {
    throw StateError(
      'Expected insufficient_scope for $missingScope, got $challenge',
    );
  }
  requireNoRpcResult(response);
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
