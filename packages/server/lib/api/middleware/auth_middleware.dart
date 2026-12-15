import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/api/http/cookies.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/enum.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

@Injectable(order: 3)
class AuthMiddleware {
  AuthMiddleware(
    this._authCase,
    this._sessionCase,
  );

  static final _log = Logger('AuthMiddleware');

  final AuthCase _authCase;
  final SessionCase _sessionCase;

  ///
  /// Extract and verify bearer JWT.
  /// If ok, save it in request.context[kContextJwtKey]
  ///
  Middleware get verifyBearerJwt => requireBearerJwt();

  Middleware requireBearerJwt({String body = 'Unauthorized'}) =>
      (innerHandler) => (request) async {
        if (request.headers.containsKey(kHeaderAuthorization)) {
          final JwtEntity jwt;
          try {
            jwt = _authCase.parseAndVerifyJwt(
              token: _extractAuthTokenFromHeaders(request.headers),
            );
          } catch (e) {
            _log.warning('JWT verification failed', e);
            return Response.unauthorized(body);
          }
          // A signed JWT whose session or credential was revoked must not
          // reach bearer-only routes (it could mint a new session).
          if (!await _authCase.isAccessJwtActive(jwt)) {
            return Response.unauthorized(body);
          }
          return await innerHandler(
            request.change(context: {kContextJwtKey: jwt}),
          );
        }
        return Response.unauthorized(body);
      };

  /// Optional auth: no Bearer continues anonymous. Invalid/expired Bearer
  /// is 401 so the client can treat it as session loss, not a GraphQL
  /// `UnauthorizedException` on a still-signed-in user.
  Middleware get extractJwtClaims =>
      (innerHandler) => (request) async {
        if (!request.headers.containsKey(kHeaderAuthorization)) {
          return innerHandler(request);
        }
        final JwtEntity jwt;
        try {
          jwt = _authCase.parseAndVerifyJwt(
            token: _extractAuthTokenFromHeaders(request.headers),
          );
        } catch (e) {
          _log.warning('JWT verification failed', e);
          return Response.unauthorized(null);
        }
        if (!await _authCase.isAccessJwtActive(jwt)) {
          return Response.unauthorized(null);
        }
        return innerHandler(request.change(context: {kContextJwtKey: jwt}));
      };

  /// Bearer JWT first, then session cookie (preview / optional-auth paths).
  Middleware get extractJwtOrSessionClaims =>
      (innerHandler) => (request) async {
        final bearerJwt = _tryExtractJwt(request);
        if (bearerJwt != null) {
          if (!await _authCase.isAccessJwtActive(bearerJwt)) {
            return Response.unauthorized(null);
          }
          return innerHandler(
            request.change(context: {kContextJwtKey: bearerJwt}),
          );
        }
        final sessionToken = readCookie(
          request,
          _sessionCase.sessionCookieName(),
        );
        final accountId = await _sessionCase.resolveAccountId(sessionToken);
        if (accountId != null) {
          final jwt = JwtEntity(
            sub: accountId,
            roles: {UserRoles.user},
          )..validate();
          return innerHandler(request.change(context: {kContextJwtKey: jwt}));
        }
        return innerHandler(request);
      };

  JwtEntity? _tryExtractJwt(Request request) {
    if (!request.headers.containsKey(kHeaderAuthorization)) {
      return null;
    }
    try {
      return _authCase.parseAndVerifyJwt(
        token: _extractAuthTokenFromHeaders(request.headers),
      );
    } catch (e) {
      _log.fine('JWT extraction skipped', e);
      return null;
    }
  }

  String _extractAuthTokenFromHeaders(Map<String, String> headers) {
    const bearerPrefix = 'bearer ';
    final authHeader = headers[kHeaderAuthorization];

    if (authHeader == null ||
        authHeader.length < bearerPrefix.length ||
        authHeader.substring(0, bearerPrefix.length).toLowerCase() !=
            bearerPrefix) {
      throw const AuthorizationHeaderWrongException();
    }

    final token = authHeader.substring(bearerPrefix.length).trim();
    if (token.isEmpty) {
      throw const AuthorizationHeaderWrongException();
    }

    return token;
  }
}
