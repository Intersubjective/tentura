import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';

import '../agent_client_registration_controller.dart';

final class OAuthDiscoveryController {
  const OAuthDiscoveryController(this._issuer, this._resources);

  static const authorizationServerPath =
      '/.well-known/oauth-authorization-server';
  static const protectedResourcePath = '/.well-known/oauth-protected-resource';
  static const authorizePath = '/oauth/authorize';
  static const tokenPath = '/oauth/token';
  static const revokePath = '/oauth/revoke';

  final Uri _issuer;
  final AgentResourceRegistry _resources;

  Response authorizationServer(Request request) => _json({
    'issuer': _issuer.origin,
    'authorization_endpoint': _issuer.resolve(authorizePath).toString(),
    'token_endpoint': _issuer.resolve(tokenPath).toString(),
    'registration_endpoint': _issuer
        .resolve(AgentClientRegistrationController.path)
        .toString(),
    'revocation_endpoint': _issuer.resolve(revokePath).toString(),
    'response_types_supported': ['code'],
    'code_challenge_methods_supported': ['S256'],
    'client_id_metadata_document_supported': true,
    'token_endpoint_auth_methods_supported': ['none'],
    'grant_types_supported': ['authorization_code', 'refresh_token'],
    'authorization_response_iss_parameter_supported': true,
  });

  Future<Response> protectedResource(String path) async {
    final resource = await _resources.resolve(_issuer.replace(path: path));
    if (resource == null) return Response.notFound(null);

    return _json({
      'resource': resource.uri,
      'authorization_servers': [_issuer.origin],
      'scopes_supported': resource.scopes,
    });
  }

  static Response _json(Map<String, Object> metadata) => Response.ok(
    jsonEncode(metadata),
    headers: const {kHeaderContentType: kContentApplicationJson},
  );
}
