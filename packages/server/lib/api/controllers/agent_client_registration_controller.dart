import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/api/http/cookies.dart';
import 'package:tentura_server/api/http/json_body.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/agent_redirect_uris.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';

@Injectable(env: [Environment.dev, Environment.prod])
final class AgentClientRegistrationController {
  const AgentClientRegistrationController(this._clients);

  static const path = '/oauth/register';
  static const _publicAuthMethod = 'none';

  final AgentAuthRepositoryPort _clients;

  Future<Response> post(Request request) async {
    final body = await readJsonObject(request);
    if (body == null) return _json(400, {'error': 'invalid_client_metadata'});

    final redirectUris = AgentRedirectUris.tryParse(body['redirect_uris']);
    if (redirectUris == null) {
      return _json(400, {'error': 'invalid_redirect_uri'});
    }

    final Object? name = body['client_name'];
    if ((name != null && (name is! String || !isValidAgentClientName(name))) ||
        (body.containsKey('token_endpoint_auth_method') &&
            body['token_endpoint_auth_method'] != _publicAuthMethod)) {
      return _json(400, {'error': 'invalid_client_metadata'});
    }
    final clientName = name is String ? name : null;
    final id = await _clients.registerDynamicClient(
      redirectUris: redirectUris,
      clientName: clientName,
    );
    if (id == null) return _json(503, {'error': 'temporarily_unavailable'});

    return _json(201, {
      'client_id': id,
      'client_name': ?clientName,
      'redirect_uris': redirectUris.values,
      'token_endpoint_auth_method': _publicAuthMethod,
    });
  }

  Response _json(int status, Map<String, Object?> body) => Response(
    status,
    body: jsonEncode(body),
    headers: {
      kHeaderContentType: kContentApplicationJson,
      kHeaderCacheControl: kCacheControlNoStore,
    },
  );
}
