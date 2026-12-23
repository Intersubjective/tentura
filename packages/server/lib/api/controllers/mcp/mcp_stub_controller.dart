import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';

import 'package:logging/logging.dart';
import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';
import 'package:tentura_server/domain/util/oauth_secret.dart';

import '../../http/cookies.dart';
import '../oauth/oauth_discovery_controller.dart';
import 'mcp_invites_prepare.dart';
import 'mcp_onboarding_resume.dart';
import 'mcp_profile_update.dart';
import 'mcp_registry.dart';
import 'mcp_request_share.dart';
import 'mcp_request_writes.dart';
import 'mcp_tool_call.dart';

typedef _ScopedMethod = ({
  List<String> requiredScopes,
  Map<String, Object?> Function() invoke,
});

sealed class _McpCaller {
  const _McpCaller();
}

final class _OAuthCaller extends _McpCaller {
  const _OAuthCaller(this.agent);

  final AuthenticatedAgent agent;
}

/// The operator is authenticated at the transport, but an ordinary tool
/// still needs a puppet principal for scopes, budgets and operation keys.
final class McpDeveloperAccess extends _McpCaller {
  McpDeveloperAccess({
    required String token,
    required this.resolveAgent,
    required this.instructions,
    Map<String, McpTool> tools = const {},
  }) : _tokenHash = hashOAuthSecret(token),
       tools = Map.unmodifiable(tools);

  static final _bearerHeader = RegExp(
    r'^Bearer +([A-Za-z0-9._~+/-]+=*)$',
    caseSensitive: false,
  );

  final String _tokenHash;
  final String instructions;
  final Future<AuthenticatedAgent> Function(String) resolveAgent;
  final Map<String, McpTool> tools;

  bool _matchesToken(String token) {
    // Compare fixed-width digests, without branching on matching bytes.
    final supplied = hashOAuthSecret(token);
    var difference = 0;
    for (var index = 0; index < _tokenHash.length; index++) {
      difference |= _tokenHash.codeUnitAt(index) ^ supplied.codeUnitAt(index);
    }
    return difference == 0;
  }
}

/// Stateless HTTP entry point for MCP.
final class McpStubController {
  const McpStubController({
    required this._resource,
    required this._publicOrigin,
    required this._resources,
    required this._bearer,
    this._toolCall,
    this._developer,
    this._registry = const McpRegistry.empty(),
  });

  static final _log = Logger('McpStubController');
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
  final McpDeveloperAccess? _developer;

  Response get(Request request) => Response(405, headers: {'allow': 'POST'});

  Future<Response> post(Request request) => _post(request);

  Future<Response> postDeveloper(Request request) async {
    final developer = _developer;
    if (developer == null) return Response.notFound(null);
    final response = await _post(request, developer: developer);
    return response.change(
      headers: {kHeaderCacheControl: kCacheControlNoStore},
    );
  }

  Future<Response> _post(
    Request request, {
    McpDeveloperAccess? developer,
  }) async {
    final startedAt = DateTime.timestamp();
    final origin = request.headers['origin'];
    if (origin != null &&
        origin != _resource.origin &&
        origin != _publicOrigin.origin) {
      return Response.forbidden(null);
    }

    final authorization = request.headers[kHeaderAuthorization] ?? '';
    final _McpCaller caller;
    if (developer != null) {
      final token = McpDeveloperAccess._bearerHeader
          .firstMatch(authorization)
          ?.group(1);
      if (token == null || !developer._matchesToken(token)) {
        return Response.unauthorized(
          null,
          headers: {'www-authenticate': 'Bearer'},
        );
      }
      caller = developer;
    } else {
      final resource = await _resources.resolve(_resource);
      final token = _bearerHeader.firstMatch(authorization)?.group(1);
      final agent =
          token == null ||
              resource == null ||
              (_developer?._matchesToken(token) ?? false)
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
      caller = _OAuthCaller(agent);
    }

    final versionHeader = request.headers['mcp-protocol-version'];
    final revision = versionHeader ?? _legacyVersion;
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
    final oauthAgent = switch (caller) {
      _OAuthCaller(:final agent) => agent,
      McpDeveloperAccess() => null,
    };
    var usedPrincipal = oauthAgent?.principal;
    bool permits(AgentPrincipal principal, List<String> required) =>
        required.every(principal.effectiveScopes.contains);

    Map<String, Object?> result;
    switch (method) {
      case 'initialize':
        result = {
          'protocolVersion': _legacyVersion,
          'capabilities': _capabilities,
          'serverInfo': _serverInfo,
          'instructions': ?(developer?.instructions ?? _registry.instructions),
        };
      case 'server/discover':
        result = {
          'resultType': 'complete',
          'supportedVersions': [_currentVersion, _legacyVersion],
          'capabilities': _capabilities,
          '_meta': const {'io.modelcontextprotocol/serverInfo': _serverInfo},
          'instructions': ?developer?.instructions,
        };
      case 'ping':
      case 'notifications/initialized' when !hasId:
        result = const {};
      case 'tools/list':
        result = {
          'tools': [
            for (final MapEntry(key: name, value: tool)
                in registry.describeTools(oauthAgent).entries)
              if (oauthAgent == null ||
                  permits(oauthAgent.principal, tool.requiredScopes))
                _describeTool(
                  name,
                  tool,
                  requiresActor: developer != null,
                  modern: revision == _currentVersion,
                ),
            if (developer != null)
              for (final MapEntry(key: name, value: tool)
                  in developer.tools.entries)
                _describeTool(name, tool),
          ],
        };
      case 'tools/call':
        final toolCall = _toolCall;
        if (toolCall == null) {
          return _error(id, -32603, 'Tool calls unavailable');
        }
        try {
          if (target is! String) return _error(id, -32602, 'Invalid params');
          final submitted = switch (params['arguments']) {
            null => const <String, Object?>{},
            final Map<String, Object?> arguments => arguments,
            _ => null,
          };
          if (developer?.tools[target] case final tool?) {
            if (submitted == null) return _error(id, -32602, 'Invalid params');
            result = await toolCall.callOperatorTool(tool, submitted);
            break;
          }
          final AuthenticatedAgent agent;
          switch (caller) {
            case _OAuthCaller(agent: final authenticated):
              agent = authenticated;
            case McpDeveloperAccess(:final resolveAgent):
              final actor = submitted?['act_as'];
              if (actor is! String || actor.isEmpty) {
                return _error(id, -32602, 'Invalid params');
              }
              agent = await resolveAgent(actor);
          }
          final principal = agent.principal;
          usedPrincipal = principal;
          await toolCall.checkBurst(principal.grantId);
          final tool = registry.toolFor(target, agent);
          if (tool == null) return _error(id, -32602, 'Unknown tool');
          final scopes = switch (target) {
            mcpRequestShareName when submitted?['preapprove'] == true => [
              ...tool.requiredScopes,
              'admission.write',
            ],
            // An invitee who accepts joins without another decision.
            mcpPostCreateRequestName
                when mcpSelectsInvitees(submitted?['invitees']) =>
              [
                ...tool.requiredScopes,
                'admission.write',
              ],
            // Naming a Request queues its share, as tentura_request_share does.
            mcpInvitesPrepareName when submitted?['request_id'] != null => [
              ...tool.requiredScopes,
              'requests.write',
            ],
            _ => tool.requiredScopes,
          };
          if (!permits(principal, scopes)) {
            return _insufficientScope(scopes);
          }
          if (submitted == null) return _error(id, -32602, 'Invalid params');
          final arguments = developer == null
              ? submitted
              : ({...submitted}..remove('act_as'));
          if (target == mcpProfileUpdateName) {
            validateMcpProfileUpdateArguments(arguments);
          }
          result = await _withTestHooks(
            request,
            () => toolCall.call(
              principal: principal,
              name: target,
              tool: tool,
              arguments: arguments,
              params: params,
              modern: revision == _currentVersion,
              exfiltrationConfirmId: developer != null,
            ),
          );
        } on McpTestCrash {
          return _error(id, -32603, 'Internal error', statusCode: 500);
        } on DevPuppetPrincipalRefused catch (refusal) {
          return _error(id, -32602, switch (refusal.kind) {
            DevPuppetRefusalKind.notPuppet => 'Unknown dev puppet',
            DevPuppetRefusalKind.devGrantRevoked => 'Dev grant revoked',
          });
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
        if (!registry.prompts.containsKey(target)) {
          return _error(id, -32602, 'Unknown prompt');
        }
        final text = registry.promptText(target, params['arguments']);
        if (text == null) return _error(id, -32602, 'Invalid prompt arguments');
        result = {
          'messages': [
            {
              'role': 'user',
              'content': {'type': 'text', 'text': text},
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
        if (oauthAgent != null &&
            !permits(oauthAgent.principal, handler.requiredScopes)) {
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
    if (usedPrincipal case final principal?) {
      await _bearer.recordUse(principal, startedAt);
    }
    if (method == 'initialize') {
      _logInitialize(
        params,
        versionHeader: versionHeader,
        oauthClientId: oauthAgent?.principal.clientId,
        respondedVersion: hasId ? _logString(result['protocolVersion']) : null,
      );
    }
    return response;
  }

  static void _logInitialize(
    Map<String, Object?> params, {
    required String? versionHeader,
    required String? oauthClientId,
    required String? respondedVersion,
  }) {
    final clientInfo = switch (params['clientInfo']) {
      final Map<String, Object?> info => info,
      _ => null,
    };
    // Log the declared modes, never the contents of capability objects.
    final elicitation = switch (params['capabilities']) {
      {'elicitation': final Map<String, Object?> modes} => {
        if (modes['form'] is Map<String, Object?>) 'form': true,
        if (modes['url'] is Map<String, Object?>) 'url': true,
      },
      _ => null,
    };
    final metadata = jsonEncode({
      'requestedProtocolVersion': _logString(params['protocolVersion']),
      'headerProtocolVersion': versionHeader,
      'clientName': _logString(clientInfo?['name']),
      'clientVersion': _logString(clientInfo?['version']),
      'elicitation': elicitation,
      'oauthClientId': oauthClientId,
      'respondedProtocolVersion': respondedVersion,
    });
    _log.info('MCP initialize $metadata');
  }

  static String? _logString(Object? value) => value is String ? value : null;

  static Map<String, Object?> _describeTool(
    String name,
    McpToolDescription tool, {
    bool requiresActor = false,
    bool modern = false,
  }) => {
    'name': name,
    'title': tool.title,
    'kind': tool.readOnlyHint
        ? 'read'
        : tool.destructiveHint
        ? 'destructive'
        : tool.openWorldHint
        ? 'outward'
        : 'private',
    'scopes': tool.requiredScopes,
    'inputSchema': _inputSchema(name, tool.inputSchema, modern, requiresActor),
    'outputSchema': tool.outputSchema,
    if (tool.requiredScopes.isNotEmpty)
      'securitySchemes': [
        {'type': 'oauth2', 'scopes': tool.requiredScopes},
      ],
    'annotations': {
      'readOnlyHint': tool.readOnlyHint,
      'openWorldHint': tool.openWorldHint,
      'destructiveHint': tool.destructiveHint,
    },
  };

  // Advertise optional expansions only on the current revision. Old clients
  // keep their frozen schema and get the original projection by default.
  static Map<String, Object?> _inputSchema(
    String name,
    Map<String, Object?> schema,
    bool modern,
    bool requiresActor,
  ) {
    final expansion = modern
        ? switch (name) {
            'tentura_people_context' => 'include_profile',
            'tentura_person_tag_evidence' => 'include_explanation',
            _ => null,
          }
        : null;
    if (!requiresActor && expansion == null) return schema;
    return {
      ...schema,
      'properties': {
        if (schema['properties'] case final Map<String, Object?> properties)
          ...properties,
        ?expansion: {'type': 'boolean'},
        if (requiresActor)
          'act_as': {'type': 'string', 'description': 'Dev puppet user id'},
      },
      if (requiresActor)
        'required': [
          if (schema['required'] case final List<Object?> required)
            ...required.where((name) => name != 'act_as'),
          'act_as',
        ],
    };
  }

  // Only a test harness supplies these: they have no HTTP input. The clock
  // moves the replay window; the hook can interrupt an onboarding run.
  static Future<T> _withTestHooks<T>(
    Request request,
    Future<T> Function() body,
  ) {
    final now = request.context['tentura.test.now'];
    final failAfter = request.context['tentura.test.onboardingFailAfter'];
    Future<T> hooked() => failAfter is FutureOr<bool> Function(String)
        ? runZoned(body, zoneValues: {mcpOnboardingFailAfterKey: failAfter})
        : body();
    return now is DateTime Function()
        ? withClock(Clock(now), hooked)
        : hooked();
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
