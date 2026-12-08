import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';

import '../oauth/oauth_discovery_controller.dart';
import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

typedef _ScopedMethod = ({
  List<String> requiredScopes,
  Map<String, Object?> Function() invoke,
});

/// Stateless HTTP entry point for MCP.
final class McpStubController {
  const McpStubController({
    required this._resource,
    required this._publicOrigin,
    required this._resources,
    required this._bearer,
    this._toolCall,
    this._registry = const McpRegistry.empty(),
  });

  static const _legacyVersion = '2025-11-25';
  static const _currentVersion = '2026-07-28';
  static const _serverInfo = {'name': 'Tentura', 'version': '1.0.0'};
  static const _capabilities = {
    'tools': <String, Object?>{},
    'resources': <String, Object?>{},
    'prompts': <String, Object?>{},
  };
  static final _bearerHeader = RegExp(
    r'^Bearer +([A-Za-z0-9_-]{43})$',
    caseSensitive: false,
  );

  final Uri _resource;
  final Uri _publicOrigin;
  final AgentResourceRegistry _resources;
  final AgentBearerCase _bearer;
  final McpToolCall? _toolCall;
  final McpRegistry _registry;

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
    final agent = token == null || resource == null
        ? null
        : await _bearer.authenticate(token, resource);
    if (agent == null) {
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

    final revision = request.headers['mcp-protocol-version'] ?? _legacyVersion;
    if (revision != _legacyVersion && revision != _currentVersion) {
      return Response.badRequest();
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

    final params = body['params'] ?? const <String, Object?>{};
    if (params is! Map<String, Object?>) {
      return _error(id, -32602, 'Invalid params');
    }
    final targetField = switch (method) {
      'tools/call' || 'prompts/get' => 'name',
      'resources/read' => 'uri',
      _ => null,
    };
    final target = params[targetField];
    if (revision == _currentVersion) {
      if (request.headers['mcp-method'] != method) {
        return _error(id, -32020, 'Mcp-Method mismatch', statusCode: 400);
      }
      if (targetField != null) {
        final name = _decodeNameHeader(request.headers['mcp-name']);
        if (name == null || name != target) {
          return _error(id, -32020, 'Mcp-Name mismatch', statusCode: 400);
        }
      }
    }
    if (targetField != null && (target is! String || target.isEmpty)) {
      return _error(id, -32602, 'Invalid params');
    }

    final hasId = body.containsKey('id');
    final registry = _registryFor(request);
    final principal = agent.principal;
    final effectiveScopes = principal.effectiveScopes;
    bool permits(List<String> required) =>
        required.every(effectiveScopes.contains);

    Map<String, Object?> result;
    switch (method) {
      case 'initialize':
        result = {
          'protocolVersion': _legacyVersion,
          'capabilities': _capabilities,
          'serverInfo': _serverInfo,
          'instructions': ?_registry.instructions,
        };
      case 'server/discover':
        result = const {
          'resultType': 'complete',
          'supportedVersions': [_currentVersion, _legacyVersion],
          'capabilities': _capabilities,
          '_meta': {'io.modelcontextprotocol/serverInfo': _serverInfo},
        };
      case 'ping':
      case 'notifications/initialized' when !hasId:
        result = const {};
      case 'tools/list':
        result = {
          'tools': [
            for (final MapEntry(key: name, value: tool)
                in registry.toolsFor(agent).entries)
              if (permits(tool.requiredScopes))
                {
                  'name': name,
                  'title': tool.title,
                  'inputSchema': tool.inputSchema,
                  'outputSchema': tool.outputSchema,
                  'annotations': {
                    'readOnlyHint': tool.readOnlyHint,
                    'openWorldHint': tool.openWorldHint,
                    'destructiveHint': tool.destructiveHint,
                  },
                },
          ],
        };
      case 'tools/call':
        final toolCall = _toolCall;
        if (toolCall == null) {
          return _error(id, -32603, 'Tool calls unavailable');
        }
        try {
          await toolCall.checkBurst(principal.grantId);
          if (target is! String) return _error(id, -32602, 'Invalid params');
          final tool = registry.toolsFor(agent)[target];
          if (tool == null) return _error(id, -32602, 'Unknown tool');
          if (!permits(tool.requiredScopes)) {
            return _insufficientScope(tool.requiredScopes);
          }
          final arguments = params['arguments'] ?? const <String, Object?>{};
          if (arguments is! Map<String, Object?>) {
            return _error(id, -32602, 'Invalid params');
          }
          result = await toolCall.call(
            principal: principal,
            name: target,
            tool: tool,
            arguments: arguments,
            params: params,
            modern: revision == _currentVersion,
          );
        } on FormatException {
          return _error(id, -32602, 'Invalid params');
        } on RateLimitedException catch (error) {
          result = McpToolCall.rateLimited(error.retryAfterSeconds ?? 1);
        }
      case 'resources/list':
        result = {
          'resources': [
            for (final resource in registry.resources.values)
              {
                'uri': resource.uri,
                'name': resource.name,
                'mimeType': resource.mimeType,
              },
          ],
        };
      case 'resources/read':
        final resource = registry.resources[target];
        if (resource == null) return _error(id, -32002, 'Resource not found');
        result = {
          'contents': [
            {
              'uri': resource.uri,
              'mimeType': resource.mimeType,
              'text': resource.text,
            },
          ],
        };
      case 'prompts/list':
        result = {
          'prompts': [
            for (final prompt in registry.prompts.values)
              {'name': prompt.name, 'title': prompt.title},
          ],
        };
      case 'prompts/get':
        final prompt = registry.prompts[target];
        if (prompt == null) return _error(id, -32602, 'Unknown prompt');
        result = {
          'messages': [
            {
              'role': 'user',
              'content': {'type': 'text', 'text': prompt.text},
            },
          ],
        };
      default:
        // Only a test harness supplies this context. It has no HTTP input.
        final registrations = request.context['tentura.test.mcpMethods'];
        final handler = registrations is Map<String, _ScopedMethod>
            ? registrations[method]
            : null;
        if (handler == null) return _error(id, -32601, 'Method not found');
        if (!permits(handler.requiredScopes)) {
          return _insufficientScope(handler.requiredScopes);
        }
        result = handler.invoke();
    }

    if (revision == _currentVersion) {
      result = switch (method) {
        'server/discover' ||
        'tools/list' ||
        'resources/list' ||
        'resources/read' ||
        'prompts/list' => {
          'resultType': 'complete',
          'ttlMs': 0,
          'cacheScope': 'private',
          ...result,
        },
        'tools/call' || 'prompts/get' => {'resultType': 'complete', ...result},
        _ => result,
      };
    }
    final response = hasId ? _json(id, 'result', result) : Response(202);
    await _bearer.recordUse(principal, startedAt);
    return response;
  }

  // Shelf context is set by the server or an in-process fixture.
  McpRegistry _registryFor(Request request) => switch (request.context) {
    {
      'tentura.test.mcpTools': final Map<String, McpTool> tools,
      'tentura.test.mcpResources': final Map<String, McpResource> resources,
      'tentura.test.mcpPrompts': final Map<String, McpPrompt> prompts,
    } =>
      McpRegistry(tools: tools, resources: resources, prompts: prompts),
    _ => _registry,
  };

  static Response _insufficientScope(
    List<String> requiredScopes,
  ) => Response.forbidden(
    null,
    headers: {
      'www-authenticate':
          'Bearer error="insufficient_scope", scope="${requiredScopes.join(' ')}"',
    },
  );

  static String? _decodeNameHeader(String? value) {
    const prefix = '=?base64?';
    const suffix = '?=';
    if (value == null || !value.startsWith(prefix) || !value.endsWith(suffix)) {
      return value;
    }
    if (value.length < prefix.length + suffix.length) return null;
    try {
      return utf8.decode(
        base64.decode(
          value.substring(prefix.length, value.length - suffix.length),
        ),
      );
    } on FormatException {
      return null;
    }
  }

  static Response _error(
    Object? id,
    int code,
    String message, {
    int statusCode = 200,
  }) => _json(id, 'error', {
    'code': code,
    'message': message,
  }, statusCode: statusCode);

  static Response _json(
    Object? id,
    String field,
    Map<String, Object?> value, {
    int statusCode = 200,
  }) => Response(
    statusCode,
    body: jsonEncode({'jsonrpc': '2.0', 'id': id, field: value}),
    headers: const {kHeaderContentType: kContentApplicationJson},
  );
}
