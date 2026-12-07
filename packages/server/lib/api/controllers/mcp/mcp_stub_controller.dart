import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';

import '../oauth/oauth_discovery_controller.dart';

typedef _ScopedMethod = ({
  List<String> requiredScopes,
  Map<String, Object?> Function() invoke,
});

/// Stateless HTTP entry point for the MCP handshake and ping.
final class McpStubController {
  const McpStubController({
    required this._resource,
    required this._publicOrigin,
    required this._resources,
    required this._bearer,
  });

  static const _legacyVersion = '2025-11-25';
  static const _currentVersion = '2026-07-28';
  static const _serverInfo = {'name': 'Tentura', 'version': '1.0.0'};
  static final _bearerHeader = RegExp(
    r'^Bearer +([A-Za-z0-9_-]{43})$',
    caseSensitive: false,
  );

  final Uri _resource;
  final Uri _publicOrigin;
  final AgentResourceRegistry _resources;
  final AgentBearerCase _bearer;

  Response get(Request request) => Response(405, headers: {'allow': 'POST'});

  Future<Response> post(Request request) async {
    final startedAt = DateTime.timestamp();
    final origin = request.headers['origin'];
    if (origin != null &&
        origin != _resource.origin &&
        origin != _publicOrigin.origin) {
      return Response.forbidden(null);
    }

    final resource = await _resources.resolve(_resource);
    final token = _bearerHeader
        .firstMatch(request.headers[kHeaderAuthorization] ?? '')
        ?.group(1);
    final principal = token == null || resource == null
        ? null
        : await _bearer.resolve(token, resource);
    if (principal == null) {
      final metadata = _publicOrigin.resolve(
        '${OAuthDiscoveryController.protectedResourcePath}${_resource.path}',
      );
      final scopes = resource?.scopes.join(' ') ?? '';
      return Response.unauthorized(
        null,
        headers: {
          'www-authenticate':
              'Bearer resource_metadata="$metadata", scope="$scopes"',
        },
      );
    }

    final Object? body;
    try {
      body = jsonDecode(await request.readAsString());
    } on FormatException {
      return _error(null, -32700, 'Parse error');
    }
    if (body is! Map<String, Object?>) {
      return _error(null, -32600, 'Invalid Request');
    }
    final id = body['id'];
    final method = body['method'];
    if (id != null && id is! String && id is! num) {
      return _error(null, -32600, 'Invalid Request');
    }
    if (body['jsonrpc'] != '2.0' || method is! String || method.isEmpty) {
      return _error(id, -32600, 'Invalid Request');
    }

    final hasId = body.containsKey('id');
    final builtin = switch (method) {
      'initialize' => const <String, Object?>{
        'protocolVersion': _legacyVersion,
        'capabilities': <String, Object?>{},
        'serverInfo': _serverInfo,
      },
      'server/discover' => const <String, Object?>{
        'resultType': 'complete',
        'supportedVersions': [_currentVersion, _legacyVersion],
        'capabilities': <String, Object?>{},
        '_meta': {'io.modelcontextprotocol/serverInfo': _serverInfo},
      },
      'ping' => const <String, Object?>{},
      'notifications/initialized' when !hasId => const <String, Object?>{},
      _ => null,
    };

    Map<String, Object?> result;
    if (builtin != null) {
      result = builtin;
    } else {
      // Only a test harness supplies this context. It has no HTTP input.
      final registrations = request.context['tentura.test.mcpMethods'];
      final handler = registrations is Map<String, _ScopedMethod>
          ? registrations[method]
          : null;
      if (handler == null) return _error(id, -32601, 'Method not found');

      if (!handler.requiredScopes.every(principal.effectiveScopes.contains)) {
        final scopes = handler.requiredScopes.join(' ');
        return Response.forbidden(
          null,
          headers: {
            'www-authenticate':
                'Bearer error="insufficient_scope", scope="$scopes"',
          },
        );
      }
      result = handler.invoke();
    }

    final response = hasId ? _json(id, 'result', result) : Response(202);
    await _bearer.recordUse(principal, startedAt);
    return response;
  }

  static Response _error(Object? id, int code, String message) =>
      _json(id, 'error', {'code': code, 'message': message});

  static Response _json(
    Object? id,
    String field,
    Map<String, Object?> value,
  ) => Response.ok(
    jsonEncode({'jsonrpc': '2.0', 'id': id, field: value}),
    headers: const {kHeaderContentType: kContentApplicationJson},
  );
}
