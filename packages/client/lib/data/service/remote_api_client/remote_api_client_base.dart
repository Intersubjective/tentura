import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:meta/meta.dart';
import 'package:rxdart/rxdart.dart' show BehaviorSubject;
import 'package:ferry/ferry.dart' show OperationRequest, OperationResponse;
import 'package:gql_exec/gql_exec.dart' show Context, HttpLinkHeaders;
import 'package:http/http.dart' as http;

import 'package:tentura_root/consts.dart';

import 'package:tentura/domain/exception/server_exception.dart';
import 'package:tentura/features/auth/domain/exception.dart';
import 'package:tentura/features/auth/domain/port/auth_session_account_change_source.dart';

import 'auth_box.dart';
import 'auth_link.dart';
import 'credentials.dart';
import 'exception.dart';
import 'session_fetch.dart';

typedef GqlFetcher =
    Stream<OperationResponse<TData, TVars>> Function<TData, TVars>(
      OperationRequest<TData, TVars> request, [
      Stream<OperationResponse<TData, TVars>> Function(
        OperationRequest<TData, TVars>,
      )?
      forward,
    ]);

abstract base class RemoteApiClientBase
    implements AuthSessionAccountChangeSource {
  RemoteApiClientBase({
    required this.authJwtExpiresIn,
    required this.apiEndpointUrl,
    required this.apiEndpointUrlV2,
    required this.requestTimeout,
    required this.userAgent,
  });

  final String userAgent;

  final String apiEndpointUrl;

  final String apiEndpointUrlV2;

  final Duration requestTimeout;

  final Duration authJwtExpiresIn;

  /// In-flight token refresh shared by every concurrent [getAuthToken] caller,
  /// so a slow server delays them instead of failing them on a short poll.
  Future<Credentials>? _tokenRefresh;

  // Share the failed result too. Pollers, Ferry and realtime must not each
  // start their own refresh loop when the server rejects the same session.
  DateTime? _retryRefreshAt;
  int _refreshFailures = 0;

  /// HTTP refreshes and socket retries use the same capped schedule. The
  /// socket adds jitter so clients don't all reconnect after a restart at once.
  @protected
  Duration retryDelay(int failures, {int jitterMilliseconds = 0}) {
    final exponent = (failures - 1).clamp(0, 6);
    return Duration(
      milliseconds: ((250 << exponent) + jitterMilliseconds).clamp(250, 10000),
    );
  }

  // A build rejection outlives the login and may precede the UI subscription.
  final _upgrade = BehaviorSubject<void>();
  Stream<void> get upgradeRequired => _upgrade.stream;

  @protected
  bool get requiresUpgrade => _upgrade.hasValue;

  @protected
  @mustCallSuper
  void requireUpgrade() {
    if (!requiresUpgrade && !_upgrade.isClosed) _upgrade.add(null);
  }

  AuthBox? _authBox;

  bool _sessionAuth = false;

  int _authGeneration = 0;
  final _authenticatedBytes = <Uri, Future<Uint8List>>{};

  /// Monotonic counter bumped on every auth transition; stale async work checks this.
  int get authGeneration => _authGeneration;

  void _bumpAuthGeneration() {
    _authGeneration++;
    _tokenRefresh = null;
    _retryRefreshAt = null;
    _refreshFailures = 0;
    _authenticatedBytes.clear();
  }

  Credentials? _sessionCredentials;

  final _sessionAccountChanges =
      StreamController<AuthSessionAccountChangedException>.broadcast();

  @override
  Stream<AuthSessionAccountChangedException> get sessionAccountChanges =>
      _sessionAccountChanges.stream;

  /// The authoritative signed-in account, once realtime has been bound.
  String? get realtimeAccountId => null;

  bool get isSessionAuth => _sessionAuth;

  /// Decoded server frames of the realtime socket; empty for a client that
  /// has none (the socket comes with `RemoteApiClientWs`).
  Stream<Map<String, dynamic>> get webSocketMessages => const Stream.empty();

  /// Sends a frame on the realtime socket; dropped without one.
  void webSocketSend(Object message) {}

  /// Pin the current bearer for a queued write. Never refresh it from a
  /// different account's session when that write reaches the transport.
  Context? pendingWriteContext(String accountId) {
    final credentials = _sessionAuth
        ? _sessionCredentials
        : _authBox?.credentials;
    if (credentials == null || credentials.userId != accountId) return null;
    // Provide the captured header instead of resolving the active session
    // in AuthLink at dispatch time.
    return const Context()
        .withEntry(const HttpAuthHeaders.noAuth())
        .withEntry(
          HttpLinkHeaders(
            headers: {
              'Authorization': 'Bearer ${credentials.accessToken}',
            },
          ),
        );
  }

  bool get hasValidToken => _sessionAuth
      ? (_sessionCredentials?.hasValidToken ?? false)
      : (_authBox?.hasValidToken ?? false);

  //
  //
  //
  @mustCallSuper
  Future<void> close() async {
    await dropAuth();
    await _sessionAccountChanges.close();
    await _upgrade.close();
  }

  ///
  /// Returns Auth Request JWT
  ///
  @mustCallSuper
  Future<String?> setAuth({
    required String seed,
    required AuthTokenFetcher authTokenFetcher,
    AuthRequestIntent? returnAuthRequestToken,
  }) async {
    if (seed.isEmpty) {
      throw const AuthenticationNoKeyException();
    }
    _bumpAuthGeneration();
    _sessionAuth = false;
    _sessionCredentials = null;
    _authBox = AuthBox.fromSeed(
      seed: seed,
      authTokenFetcher: authTokenFetcher,
    );
    return returnAuthRequestToken == null
        ? null
        : _authBox!.getAuthRequestToken(returnAuthRequestToken);
  }

  /// Cookie-session auth (web TMB). Clears seed-based auth state.
  @mustCallSuper
  Future<void> setSessionAuth() async {
    _bumpAuthGeneration();
    _authBox = null;
    _sessionAuth = true;
    _sessionCredentials = null;
  }

  /// After seed Bearer sign-in, converge to HttpOnly session cookie (web preview).
  Future<void> establishSessionFromBearer({String? authAttemptId}) async {
    if (_sessionAuth) return;
    if (_authBox == null) {
      throw const AuthenticationNoKeyException();
    }
    final bearer = (await getAuthToken()).accessToken;
    await postSessionRequest(
      uri: _sessionUri('/api/v2/session/from-bearer'),
      userAgent: userAgent,
      timeout: requestTimeout,
      bearerToken: bearer,
      authAttemptId: authAttemptId,
    );
  }

  /// Revoke server session cookie (best-effort).
  Future<void> sessionLogout() async {
    if (!_sessionAuth) return;
    try {
      await _postSessionLogout();
    } on SessionHttpException {
      /* already logged out */
    }
  }

  /// Idempotent browser cookie clear; ignores [_sessionAuth] guard.
  Future<bool> clearSessionCookie() async {
    try {
      final response = await _postSessionLogout();
      await dropAuth();
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      await dropAuth();
      return false;
    }
  }

  Future<http.Response> _postSessionLogout() => postSessionRequest(
    uri: _sessionUri('/api/v2/session/logout'),
    userAgent: userAgent,
    timeout: requestTimeout,
  );

  //
  //
  //
  @mustCallSuper
  Future<void> dropAuth() async {
    _bumpAuthGeneration();
    _authBox = null;
    _sessionAuth = false;
    _sessionCredentials = null;
  }

  //
  //
  //
  @mustCallSuper
  Future<Credentials> getAuthToken() async {
    if (requiresUpgrade) throw SessionHttpException(426);
    if (_sessionAuth) {
      final credentials = _sessionCredentials;
      if (credentials != null && credentials.hasValidToken) {
        _checkSessionAccount(credentials);
        return credentials;
      }
    } else {
      if (_authBox == null) {
        throw const AuthenticationNoKeyException();
      }
      if (_authBox!.hasValidToken) {
        return _authBox!.credentials!;
      }
    }
    final inFlight = _tokenRefresh;
    final retryAt = _retryRefreshAt;
    if (inFlight != null &&
        (retryAt == null || clock.now().isBefore(retryAt))) {
      return inFlight;
    }
    _retryRefreshAt = null;
    final refresh = _refreshToken(_authGeneration);
    _tokenRefresh = refresh;
    try {
      final credentials = await refresh;
      if (identical(_tokenRefresh, refresh)) {
        _refreshFailures = 0;
        _tokenRefresh = null;
      }
      return credentials;
    } on Object catch (error) {
      if (identical(_tokenRefresh, refresh)) {
        if (error is AuthSessionAccountChangedException) {
          _tokenRefresh = null;
        } else if (error is SessionHttpException && error.statusCode == 426) {
          requireUpgrade();
        } else {
          _retryRefreshAt = clock.now().add(retryDelay(++_refreshFailures));
        }
      }
      rethrow;
    }
  }

  /// A server can reject a token before its local expiry. Don't invalidate a
  /// newer bearer that another request has already refreshed in the meantime.
  void invalidateAuthToken(String rejected) {
    if (_sessionCredentials?.accessToken == rejected) {
      _sessionCredentials = null;
    }
    if (_authBox?.credentials?.accessToken == rejected) {
      _authBox = _authBox!.copyWith(credentials: null);
    }
  }

  Future<Credentials> _refreshToken(int generationAtStart) async {
    final credentials = _sessionAuth
        ? await _fetchSessionCredentials()
        : await _authBox!.fetchCredentials(request);
    if (generationAtStart != _authGeneration) {
      throw const AuthenticationNoKeyException();
    }
    if (_sessionAuth) _checkSessionAccount(credentials);
    if (!credentials.hasValidToken || credentials.accessToken.isEmpty) {
      throw const AuthenticationServerException(
        'Received an expired or empty bearer',
      );
    }
    if (_sessionAuth) {
      _sessionCredentials = credentials;
    } else {
      _authBox = _authBox!.copyWith(credentials: credentials);
    }
    return credentials;
  }

  void _checkSessionAccount(Credentials credentials) {
    final accountId = realtimeAccountId;
    if (accountId != null && credentials.userId != accountId) {
      _sessionCredentials = null;
      const error = AuthSessionAccountChangedException();
      _sessionAccountChanges.add(error);
      throw error;
    }
  }

  /// Authenticated GET (e.g. private room attachment binary download).
  /// Opt in to reuse for immutable resources within the current auth session.
  Future<Uint8List> fetchAuthenticatedBytes(
    Uri uri, {
    bool cacheForAuthSession = false,
  }) async {
    final generation = _authGeneration;
    final token = (await getAuthToken()).accessToken;
    if (!cacheForAuthSession) return _fetchAuthenticatedBytes(uri, token);
    if (generation != _authGeneration) {
      throw const AuthenticationNoKeyException();
    }
    return _authenticatedBytes.putIfAbsent(uri, () async {
      try {
        final bytes = await _fetchAuthenticatedBytes(uri, token);
        if (generation != _authGeneration) {
          throw const AuthenticationNoKeyException();
        }
        return bytes;
      } catch (_) {
        if (generation == _authGeneration) {
          unawaited(_authenticatedBytes.remove(uri));
        }
        rethrow;
      }
    });
  }

  Future<Uint8List> _fetchAuthenticatedBytes(Uri uri, String token) async {
    final response = await http
        .get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            kHeaderUserAgent: userAgent,
            kHeaderAccept: '*/*',
          },
        )
        .timeout(requestTimeout);
    if (response.statusCode != 200) {
      throw const ServerUnknownException();
    }
    return response.bodyBytes;
  }

  /// Authenticated GET returning a decoded JSON object (REST `/api/v2/…`).
  Future<Map<String, dynamic>> getAuthenticatedJson(Uri uri) async =>
      _getJson(uri, token: (await getAuthToken()).accessToken);

  /// GET a public JSON endpoint without requesting a bearer token.
  Future<Map<String, dynamic>> getPublicJson(Uri uri) => _getJson(uri);

  Future<Map<String, dynamic>> _getJson(Uri uri, {String? token}) async {
    final response = await http
        .get(
          uri,
          headers: {
            if (token != null) 'Authorization': 'Bearer $token',
            kHeaderUserAgent: userAgent,
            kHeaderAccept: 'application/json',
          },
        )
        .timeout(requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ServerStatusException(response.statusCode);
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Authenticated POST returning a decoded JSON object (REST `/api/v2/…`).
  Future<Map<String, dynamic>> postAuthenticatedJson(
    Uri uri, {
    Object? body,
  }) async {
    final token = (await getAuthToken()).accessToken;
    final response = await http
        .post(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            kHeaderUserAgent: userAgent,
            kHeaderAccept: 'application/json',
            if (body != null) kHeaderContentType: kContentApplicationJson,
          },
          body: body == null ? null : jsonEncode(body),
        )
        .timeout(requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ServerStatusException(response.statusCode);
    }
    if (response.body.isEmpty) {
      return const {};
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Authenticated DELETE; throws [ServerStatusException] on non-2xx so callers
  /// can map the status (e.g. 404/409) to a domain exception.
  Future<void> deleteAuthenticated(Uri uri) async {
    final token = (await getAuthToken()).accessToken;
    final response = await http
        .delete(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            kHeaderUserAgent: userAgent,
            kHeaderAccept: 'application/json',
          },
        )
        .timeout(requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ServerStatusException(response.statusCode);
    }
  }

  //
  //
  //
  Stream<OperationResponse<TData, TVars>> request<TData, TVars>(
    OperationRequest<TData, TVars> request, [
    Stream<OperationResponse<TData, TVars>> Function(
      OperationRequest<TData, TVars>,
    )?
    forward,
  ]);

  Uri _sessionUri(String path) =>
      Uri.parse(apiEndpointUrlV2).replace(path: path, query: '');

  Future<Credentials> _fetchSessionCredentials() async {
    final response = await postSessionRequest(
      uri: _sessionUri('/api/v2/session/access-token'),
      userAgent: userAgent,
      timeout: requestTimeout,
    );
    final json = await decodeJsonResponse(response);
    return Credentials(
      userId: json['subject'] as String,
      accessToken: json['access_token'] as String,
      expiresAt: DateTime.timestamp().add(
        Duration(seconds: json['expires_in'] as int),
      ),
    );
  }
}
