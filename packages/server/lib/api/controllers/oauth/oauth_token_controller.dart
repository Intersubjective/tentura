import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/use_case/oauth_token_case.dart';

import '../../http/cookies.dart';
import '../../http/oauth_form.dart';

final class OAuthTokenController {
  const OAuthTokenController(this._tokens);

  final OAuthTokenCase _tokens;
  static final _pkceVerifier = RegExp(r'^[A-Za-z0-9._~-]{43,128}$');
  static const _jsonHeaders = {
    kHeaderContentType: kContentApplicationJson,
    kHeaderCacheControl: kCacheControlNoStore,
    'pragma': 'no-cache',
  };

  Future<Response> token(Request request) async {
    final fields = await readOAuthForm(request);
    final grantType = fields?['grant_type'];
    if (fields == null || grantType == null || grantType.isEmpty) {
      return _error('invalid_request');
    }
    if (grantType != 'authorization_code' && grantType != 'refresh_token') {
      return _error('unsupported_grant_type');
    }
    final clientId = fields['client_id'];
    final resource = fields['resource'];
    if (clientId == null || clientId.isEmpty || resource == null) {
      return _error('invalid_request');
    }
    final resourceUri = Uri.tryParse(resource);
    if (resourceUri == null) return _error('invalid_target');

    if (grantType == 'refresh_token') {
      final token = fields['refresh_token'];
      if (token == null || token.isEmpty) return _error('invalid_request');
      return _response(
        await _tokens.exchangeRefresh(
          refreshToken: token,
          clientId: clientId,
          resource: resourceUri,
          requestedScopes: fields['scope']
              ?.split(' ')
              .where((s) => s.isNotEmpty)
              .toSet(),
        ),
      );
    }

    final code = fields['code'];
    final redirectUri = fields['redirect_uri'];
    final verifier = fields['code_verifier'];
    if (code == null ||
        code.isEmpty ||
        redirectUri == null ||
        redirectUri.isEmpty ||
        verifier == null) {
      return _error('invalid_request');
    }
    if (!_pkceVerifier.hasMatch(verifier)) return _error('invalid_grant');
    return _response(
      await _tokens.exchangeCode(
        code: code,
        clientId: clientId,
        redirectUri: redirectUri,
        verifier: verifier,
        resource: resourceUri,
      ),
    );
  }

  static Response _response(OAuthTokenExchange result) {
    return switch (result) {
      OAuthTokenFailure.invalidGrant => _error('invalid_grant'),
      OAuthTokenFailure.invalidTarget => _error('invalid_target'),
      OAuthIssuedTokens() => Response.ok(
        jsonEncode({
          'access_token': result.accessToken,
          'refresh_token': result.refreshToken,
          'token_type': 'Bearer',
          'expires_in': OAuthTokenCase.accessLifetime.inSeconds,
          'scope': result.scopes.join(' '),
        }),
        headers: _jsonHeaders,
      ),
    };
  }

  Future<Response> revoke(Request request) async {
    final fields = await readOAuthForm(request, opaqueToken: true);
    final token = fields?['token'];
    final clientId = fields?['client_id'];
    if (token == null || clientId == null || clientId.isEmpty) {
      return _error('invalid_request');
    }
    await _tokens.revoke(token: token, clientId: clientId);
    return Response.ok(null);
  }

  static Response _error(String code) => Response.badRequest(
    body: jsonEncode({'error': code}),
    headers: _jsonHeaders,
  );
}
