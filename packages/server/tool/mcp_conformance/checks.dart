import 'dart:convert';

import 'package:http/http.dart' as http;

import 'probe.dart';

Map<String, Future<void> Function()> conformanceChecks(
  McpProbe probe, {
  required String liveToken,
  required String revokedToken,
  required String? limitedToken,
  required String missingScope,
}) {
  final checks = <String, Future<void> Function()>{
    ..._authorizationChecks(probe, legacyRevision, revokedToken),
    '$legacyRevision initialize without a session': () =>
        probe.initialize(liveToken),
    '$currentRevision server/discover': () => probe.discover(liveToken),
    '$legacyRevision ping': () => probe.ping(liveToken),
  };
  if (limitedToken == null) return checks;

  checks.addAll({
    ..._authorizationChecks(probe, currentRevision, revokedToken),
    '$currentRevision ping': () =>
        probe.ping(liveToken, revision: currentRevision),
    for (final revision in [legacyRevision, currentRevision])
      ..._revisionChecks(
        probe,
        revision,
        liveToken,
        limitedGrant: (token: limitedToken, missingScope: missingScope),
      ),
    'Unsupported MCP protocol version': () =>
        _rejectUnsupportedRevision(probe, liveToken),
  });
  return checks;
}

/// Runs the shared wire checks with the QA route's operator bearer contract.
Map<String, Future<void> Function()> devConformanceChecks(
  McpProbe probe, {
  required String token,
  required String readableToolName,
}) => {
  '$legacyRevision initialize without a session': () => probe.initialize(token),
  '$currentRevision server/discover': () => probe.discover(token),
  for (final revision in [legacyRevision, currentRevision]) ...{
    '$revision ping': () => probe.ping(token, revision: revision),
    '$revision rejects a missing bearer': () async =>
        _requireDevUnauthorized(await probe.post('ping', revision: revision)),
    '$revision rejects a wrong bearer': () async => _requireDevUnauthorized(
      await probe.post('ping', token: '$token-wrong', revision: revision),
    ),
    ..._revisionChecks(
      probe,
      revision,
      token,
      includePrompts: false,
      readableToolName: readableToolName,
    ),
    '$revision rejects an unsupported MCP protocol version': () =>
        _rejectUnsupportedRevision(probe, token, revision: revision),
  },
};

void _requireDevUnauthorized(http.Response response) {
  requireStatus(response, 401);
  final challenge = response.headers['www-authenticate'];
  if (challenge != 'Bearer') {
    throw StateError('Expected WWW-Authenticate Bearer, got $challenge');
  }
  requireNoRpcResult(response);
}

Future<void> _rejectUnsupportedRevision(
  McpProbe probe,
  String token, {
  String? revision,
}) async {
  final response = await probe.post(
    'ping',
    token: token,
    revision: revision,
    protocolVersionHeader: '2024-01-01',
  );
  requireStatus(response, 400);
  requireNoRpcResult(response);
}

Map<String, Future<void> Function()> _authorizationChecks(
  McpProbe probe,
  String revision,
  String revokedToken,
) => {
  '$revision unauthenticated POST receives the resource challenge': () async =>
      probe.expectUnauthorized(await probe.post('ping', revision: revision)),
  '$revision revoked grant receives the resource challenge': () async =>
      probe.expectUnauthorized(
        await probe.post('ping', token: revokedToken, revision: revision),
      ),
};

Map<String, Future<void> Function()> _revisionChecks(
  McpProbe probe,
  String revision,
  String token, {
  bool includePrompts = true,
  String? readableToolName,
  ({String token, String missingScope})? limitedGrant,
}) {
  Future<http.Response> post(
    String method, {
    Map<String, Object?>? params,
    String? methodHeader,
    String? nameHeader,
  }) => probe.post(
    method,
    token: token,
    revision: revision,
    params: params,
    methodHeader: methodHeader,
    nameHeader: nameHeader,
  );

  Future<List<Map<String, Object?>>> list(String collection) async =>
      _entries(requireResult(await post('$collection/list')), collection);

  // The probe only calls a listed read-only tool with no required arguments.
  Future<List<Map<String, Object?>>>? listedTools;
  Future<List<Map<String, Object?>>>? listedResources;
  Future<List<Map<String, Object?>>>? listedPrompts;

  Future<List<Map<String, Object?>>> tools() => listedTools ??= list('tools');
  Future<List<Map<String, Object?>>> resources() =>
      listedResources ??= list('resources');
  Future<List<Map<String, Object?>>> prompts() =>
      listedPrompts ??= list('prompts');

  Future<String> readableTool() async => _target(
    (await tools()).where(
      (tool) =>
          _canCallWithoutArguments(tool) &&
          (readableToolName == null || tool['name'] == readableToolName),
    ),
    'name',
  );

  return {
    '$revision tools/list': () async {
      await tools();
    },
    '$revision tools/call': () async {
      final result = requireResult(
        await post('tools/call', params: {'name': await readableTool()}),
      );
      if (result['isError'] == true) {
        throw StateError('The read-only tool returned an error');
      }
    },
    '$revision resources/list': () async {
      await resources();
    },
    '$revision resources/read': () async {
      final uri = _target(await resources(), 'uri');
      final result = requireResult(
        await post('resources/read', params: {'uri': uri}),
      );
      if (!_entries(result, 'contents').any((entry) => entry['uri'] == uri)) {
        throw StateError('Expected contents for $uri');
      }
    },
    if (includePrompts) ...{
      '$revision prompts/list': () async {
        await prompts();
      },
      '$revision prompts/get': () async {
        final name = _target(await prompts(), 'name');
        _entries(
          requireResult(await post('prompts/get', params: {'name': name})),
          'messages',
        );
      },
    },
    '$revision malformed JSON (-32700)': () async {
      requireRpcError(
        await probe.postBody(
          '{',
          token: token,
          revision: revision,
          method: 'ping',
        ),
        -32700,
        id: null,
      );
    },
    '$revision invalid JSON-RPC version (-32600)': () async {
      requireRpcError(
        await probe.postBody(
          jsonEncode({'id': probeId, 'method': 'ping'}),
          token: token,
          revision: revision,
          method: 'ping',
        ),
        -32600,
      );
    },
    '$revision unknown method (-32601)': () async {
      requireRpcError(await post('conformance/unknown'), -32601);
    },
    '$revision unknown tool (-32602)': () async {
      final names = (await tools()).map((tool) => tool['name']).toSet();
      var name = 'conformance_unknown_tool';
      while (names.contains(name)) {
        name = '_$name';
      }
      requireRpcError(await post('tools/call', params: {'name': name}), -32602);
    },
    '$revision unknown resource (-32002)': () async {
      requireRpcError(
        await post(
          'resources/read',
          params: {'uri': 'tentura://conformance/unknown'},
        ),
        -32002,
      );
    },
    if (includePrompts) ...{
      '$revision unknown prompt (-32602)': () async {
        requireRpcError(
          await post(
            'prompts/get',
            params: {'name': 'conformance_unknown_prompt'},
          ),
          -32602,
        );
      },
    },
    if (limitedGrant case (:final token, :final missingScope))
      '$revision limited grant receives the insufficient_scope challenge':
          () async {
            final visible = _entries(
              requireResult(
                await probe.post(
                  'tools/list',
                  token: token,
                  revision: revision,
                ),
              ),
              'tools',
            ).map((tool) => tool['name']).toSet();
            final name = _target(
              (await tools()).where(
                (tool) =>
                    _canCallWithoutArguments(tool) &&
                    !visible.contains(tool['name']),
              ),
              'name',
            );
            final response = await probe.post(
              'tools/call',
              token: token,
              revision: revision,
              params: {'name': name},
            );
            requireInsufficientScope(response, missingScope);
          },
    '$revision rejects a foreign Origin': () async {
      final response = await probe.post(
        'ping',
        token: token,
        revision: revision,
        origin: 'https://mcp-conformance.invalid',
      );
      requireStatus(response, 403);
    },
    if (revision == currentRevision) ...{
      '$revision rejects an Mcp-Method mismatch': () async {
        requireRpcError(
          await post('ping', methodHeader: 'tools/list'),
          -32020,
          status: 400,
        );
      },
      '$revision rejects an Mcp-Name mismatch': () async {
        final tool = await readableTool();
        requireRpcError(
          await post(
            'tools/call',
            params: {'name': tool},
            nameHeader: 'other_$tool',
          ),
          -32020,
          status: 400,
        );
      },
    },
  };
}

List<Map<String, Object?>> _entries(Map<String, Object?> result, String key) {
  final entries = result[key];
  if (entries is! List<Object?>) throw StateError('Expected a $key array');
  return [
    for (final entry in entries)
      if (entry is Map<String, Object?>)
        entry
      else
        throw StateError('Expected an object in $key'),
  ];
}

String _target(Iterable<Map<String, Object?>> entries, String field) {
  for (final entry in entries) {
    final target = entry[field];
    if (target is String && target.isNotEmpty) return target;
  }
  throw StateError('No suitable listed entry with $field');
}

bool _canCallWithoutArguments(Map<String, Object?> tool) {
  final annotations = tool['annotations'];
  final schema = tool['inputSchema'];
  if (annotations is! Map<String, Object?> ||
      annotations['readOnlyHint'] != true ||
      schema is! Map<String, Object?>) {
    return false;
  }
  final required = schema['required'];
  return required == null || required is List<Object?> && required.isEmpty;
}
