import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/api/http/auth_invite_required_page.dart';
import 'package:tentura_server/api/http/auth_page_language.dart';
import 'package:tentura_server/api/http/cookies.dart';
import 'package:tentura_server/api/http/oauth_form.dart';
import 'package:tentura_server/api/http/oauth_return_uri.dart';
import 'package:tentura_server/api/http/oauth_state_codec.dart';
import 'package:tentura_server/api/http/oauth_warmup_interstitial_page.dart';
import 'package:tentura_server/api/http/oidc_confirmation_page.dart';
import 'package:tentura_server/app/sentry/auth_telemetry.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/use_case/oidc_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import '_base_controller.dart';

/// OAuth start, link and callback on the app host for one OIDC provider.
/// Paths, link tokens, telemetry and return values follow the provider's slug.
@Injectable(order: 3)
final class AuthOidcController extends BaseController {
  static final _log = Logger('AuthOidcController');
  const AuthOidcController(
    super.env,
    this._oidcProvider,
    this._oidcCase,
    this._sessionCase,
    this._oauthStateCodec,
  );

  final OidcProviderPort _oidcProvider;
  final OidcCase _oidcCase;
  final SessionCase _sessionCase;
  final OAuthStateCodec _oauthStateCodec;

  OidcProviderId get _provider => _oidcProvider.id;
  String get _slug => _provider.slug;

  bool get isConfigured => _oidcProvider.isConfigured;

  /// `GET /api/auth/<slug>/start?invite=…&returnTo=…&auth_attempt_id=…`
  Future<Response> start(Request request) async {
    final queryAttemptId = sanitizeAuthAttemptIdQuery(
      request.url.queryParameters['auth_attempt_id'],
    );
    if (queryAttemptId != null) {
      await tagAuthAttempt(
        request: request,
        authAttemptId: queryAttemptId,
        authMethod: _slug,
      );
    }
    if (!_oidcProvider.isConfigured) {
      await emitAuthOutcome(
        '${_slug}_start_outcome',
        authOutcome: 'misconfigured',
        authAttemptId: queryAttemptId,
        authMethod: _slug,
        request: request,
      );
      return Response(503, body: '${_provider.label} OAuth is not configured');
    }
    final inviteId = request.url.queryParameters['invite'];
    final returnTo = sanitizeOAuthReturnTo(
      raw: request.url.queryParameters['returnTo'],
      publicOrigin: env.publicOrigin,
    );
    return _beginAuthorize(
      request: request,
      inviteId: inviteId,
      returnTo: returnTo,
      authAttemptId: queryAttemptId,
    );
  }

  /// `POST /api/auth/<slug>/link/intent` (Bearer) — mint a short-lived,
  /// signed link token (`lt`) bound to the calling account and return the
  /// top-level navigation URL the WASM client opens. The `lt` is not the
  /// security boundary: `link/start` additionally requires the caller's
  /// `__Host-tentura_session` cookie to resolve to the same account, and the
  /// final strict-link is idempotent, so a replayed `lt` is a no-op.
  Future<Response> linkIntent(Request request) async {
    final jwt = request.context[kContextJwtKey] as JwtEntity?;
    if (jwt == null || jwt.sub.isEmpty) {
      return Response.unauthorized(null);
    }
    if (!_oidcProvider.isConfigured) {
      return Response(503, body: '${_provider.label} OAuth is not configured');
    }
    final lt = _mintLinkToken(jwt.sub);
    final url = Uri.parse(env.publicOrigin)
        .replace(
          path: '/api/auth/$_slug/link/start',
          queryParameters: {'lt': lt},
        )
        .toString();
    return Response.ok(
      jsonEncode({'url': url}),
      headers: {
        kHeaderContentType: kContentApplicationJson,
        kHeaderCacheControl: kCacheControlNoStore,
      },
    );
  }

  /// `GET /api/auth/<slug>/link/start?lt=…` — top-level navigation from the
  /// WASM client. Verifies the `lt`, requires a matching session cookie, then
  /// redirects to the provider with `linkAccountId` carried in the signed OAuth
  /// state cookie.
  Future<Response> linkStart(Request request) async {
    if (!_oidcProvider.isConfigured) {
      return Response(503, body: '${_provider.label} OAuth is not configured');
    }
    final linkAccountId = _verifyLinkToken(request.url.queryParameters['lt']);
    if (linkAccountId == null) {
      return Response.found(_linkReturn('error'));
    }
    // The session cookie is the real boundary: only the authenticated owner of
    // the target account may attach an identity to it.
    final sessionAccount = await _sessionCase.resolveAccountId(
      readCookie(request, _sessionCase.sessionCookieName()),
    );
    if (sessionAccount == null || sessionAccount != linkAccountId) {
      return Response.found(_linkReturn('error'));
    }
    return _beginAuthorize(
      request: request,
      returnTo: _linkReturn(_slug),
      linkAccountId: linkAccountId,
    );
  }

  Future<Response> _beginAuthorize({
    required Request request,
    required String returnTo,
    String? inviteId,
    String? linkAccountId,
    String? authAttemptId,
  }) async {
    final state = _randomUrlSafe(16);
    final codeVerifier = _randomUrlSafe(32);
    final nonce = _randomUrlSafe(16);
    final redirectUri = _callbackUri().toString();
    final payload = OAuthStatePayload(
      provider: _provider,
      state: state,
      codeVerifier: codeVerifier,
      nonce: nonce,
      inviteId: inviteId,
      linkAccountId: linkAccountId,
      authAttemptId: authAttemptId,
      returnTo: returnTo,
    );
    final signed = _oauthStateCodec.encode(payload);
    final oauthStateParam = authAttemptId != null && authAttemptId.isNotEmpty
        ? '$state.$authAttemptId'
        : state;
    final authorizeUri = _oidcProvider.buildAuthorizeUri(
      redirectUri: redirectUri,
      state: oauthStateParam,
      codeChallenge: _codeChallenge(codeVerifier),
      nonce: nonce,
    );
    await emitAuthOutcome(
      '${_slug}_start_outcome',
      authOutcome: 'redirected',
      authAttemptId: authAttemptId,
      authMethod: _slug,
      request: request,
    );
    final oauthCookie = buildSetCookie(
      name: kCookieOAuthStateName,
      value: signed,
      maxAgeSeconds: kOAuthStateExpiresIn,
    );
    if (_shouldPreload(returnTo)) {
      return Response.ok(
        renderOAuthWarmupInterstitial(redirectUri: authorizeUri.toString()),
        headers: withSetCookie(
          {
            kHeaderContentType: 'text/html; charset=utf-8',
            kHeaderCacheControl: kCacheControlNoStore,
          },
          oauthCookie,
        ),
      );
    }
    return Response.found(
      authorizeUri.toString(),
      headers: withSetCookie(
        {kHeaderCacheControl: kCacheControlNoStore},
        oauthCookie,
      ),
    );
  }

  /// `GET /api/auth/<slug>/callback?code=…&state=…`
  Future<Response> callback(
    Request request, {
    Future<void> Function(String tx, String accountId)? onNewOAuthAccount,
  }) async {
    if (!_oidcProvider.isConfigured) {
      return Response(503, body: '${_provider.label} OAuth is not configured');
    }
    final code = request.url.queryParameters['code'] ?? '';
    final rawState = request.url.queryParameters['state'] ?? '';
    final (csrfState, queryAttemptId) = parseOAuthStateQuery(rawState);
    if (queryAttemptId != null) {
      await tagAuthAttempt(
        request: request,
        authAttemptId: queryAttemptId,
        authMethod: _slug,
      );
    }
    if (code.isEmpty || rawState.isEmpty) {
      await emitAuthOutcome(
        '${_slug}_callback_outcome',
        authOutcome: 'missing_code_or_state',
        authAttemptId: queryAttemptId,
        authMethod: _slug,
        request: request,
      );
      // The provider sends the person back with `?error=access_denied` (no code)
      // when they cancel. Land them on the start page like every other failed
      // callback below, not on a bare 400 text page with no way back — or, in
      // Settings link mode, back on Sign-in methods with `linked=error`.
      // The start page reads `auth_error` to say what happened (#418).
      final cancelled = request.url.queryParameters['error'] == 'access_denied';
      return _callbackFailure(
        request,
        reason: cancelled ? _authErrorCancelled : _authErrorFailed,
      );
    }
    final oauthCookie = readCookie(request, kCookieOAuthStateName);
    if (oauthCookie == null || oauthCookie.isEmpty) {
      await emitAuthOutcome(
        '${_slug}_callback_outcome',
        authOutcome: 'missing_state_cookie',
        authAttemptId: queryAttemptId,
        authMethod: _slug,
        request: request,
      );
      return _oauthStateError(reason: _authErrorFailed);
    }
    final payload = _decodeOwnState(oauthCookie);
    if (payload == null) {
      await emitAuthOutcome(
        '${_slug}_callback_outcome',
        authOutcome: 'state_mismatch',
        authAttemptId: queryAttemptId,
        authMethod: _slug,
        request: request,
      );
      return _oauthStateError(reason: _authErrorFailed);
    }
    final signedAttemptId = sanitizeAuthAttemptIdQuery(payload.authAttemptId);
    final attemptId = signedAttemptId ?? queryAttemptId;
    if (attemptId != null) {
      await tagAuthAttempt(
        request: request,
        authAttemptId: attemptId,
        authMethod: _slug,
      );
    }
    if (payload.state != csrfState) {
      await emitAuthOutcome(
        '${_slug}_callback_outcome',
        authOutcome: 'state_mismatch',
        authAttemptId: attemptId,
        authMethod: _slug,
        request: request,
      );
      return _callbackFailure(request, payload: payload);
    }
    final redirectUri = _callbackUri().toString();
    OidcIdentity identity;
    try {
      identity = await _oidcProvider.exchangeCode(
        code: code,
        redirectUri: redirectUri,
        codeVerifier: payload.codeVerifier,
        expectedNonce: payload.nonce,
      );
    } catch (e, st) {
      _log.severe('${_provider.label} OAuth token exchange failed', e, st);
      await emitAuthOutcome(
        '${_slug}_callback_outcome',
        authOutcome: 'token_exchange_failed',
        authAttemptId: attemptId,
        authMethod: _slug,
        request: request,
      );
      return _callbackFailure(request, payload: payload);
    }

    // Settings link mode: strict-link to the existing account; NEVER call
    // complete/createSession (that would switch/mint a session).
    final linkAccountId = payload.linkAccountId;
    if (linkAccountId != null && linkAccountId.isNotEmpty) {
      final clearOauth = withSetCookie(
        {kHeaderCacheControl: kCacheControlNoStore},
        buildClearCookie(kCookieOAuthStateName),
      );
      try {
        await _oidcCase.link(
          accountId: linkAccountId,
          type: _provider.credentialType,
          identity: identity,
        );
      } on CredentialConflictException {
        await emitAuthOutcome(
          '${_slug}_callback_outcome',
          authOutcome: 'credential_conflict',
          authAttemptId: attemptId,
          authMethod: _slug,
          request: request,
        );
        return Response.found(_linkReturn('conflict'), headers: clearOauth);
      } on ContactConflictException {
        await emitAuthOutcome(
          '${_slug}_callback_outcome',
          authOutcome: 'credential_conflict',
          authAttemptId: attemptId,
          authMethod: _slug,
          request: request,
        );
        return Response.found(_linkReturn('conflict'), headers: clearOauth);
      }
      return Response.found(_linkReturn(_slug), headers: clearOauth);
    }

    if (await _oidcCase.needsNewAccountConfirmation(
      identity,
      type: _provider.credentialType,
      inviteId: payload.inviteId,
    )) {
      return _askForConfirmation(
        request,
        identity: identity,
        returnTo: payload.returnTo,
        inviteId: payload.inviteId,
        attemptId: attemptId,
      );
    }

    return _completeSignIn(
      request,
      identity: identity,
      returnTo: payload.returnTo,
      inviteId: payload.inviteId,
      attemptId: attemptId,
      outcomeEvent: '${_slug}_callback_outcome',
      newAccountConfirmed: false,
      onNewOAuthAccount: onNewOAuthAccount,
    );
  }

  /// `POST /api/auth/<slug>/confirm` — the answer to [_confirmationPage].
  /// The cookie stays after a new profile is made, so submitting the same form
  /// again signs in to it.
  Future<Response> confirm(
    Request request, {
    Future<void> Function(String tx, String accountId)? onNewOAuthAccount,
  }) async {
    if (!_oidcProvider.isConfigured) {
      return Response(503, body: '${_provider.label} OAuth is not configured');
    }
    final payload = _oauthStateCodec.decodeConfirmation(
      readCookie(request, kCookieOidcConfirmationName) ?? '',
    );
    final form = await readOAuthForm(request);
    final choice = OidcConfirmationChoice.values
        .asNameMap()[form?[OidcConfirmationChoice.field]];
    if (payload == null ||
        payload.provider != _provider ||
        payload.formToken != form?[kOidcConfirmationTokenField] ||
        choice == null) {
      await emitAuthOutcome(
        '${_slug}_confirm_outcome',
        authOutcome: 'invalid_confirmation',
        authMethod: _slug,
        request: request,
      );
      return _oauthStateError(reason: _authErrorFailed);
    }
    switch (choice) {
      case OidcConfirmationChoice.existing:
        await emitAuthOutcome(
          '${_slug}_confirm_outcome',
          authOutcome: 'existing_profile',
          authAttemptId: payload.authAttemptId,
          authMethod: _slug,
          request: request,
        );
        return Response.found(
          _signInOrigin(payload.returnTo),
          headers: withSetCookie(
            {kHeaderCacheControl: kCacheControlNoStore},
            buildClearCookie(kCookieOidcConfirmationName),
          ),
        );
      case OidcConfirmationChoice.create:
        return _completeSignIn(
          request,
          identity: payload.identity,
          returnTo: payload.returnTo,
          inviteId: payload.inviteId,
          attemptId: payload.authAttemptId,
          outcomeEvent: '${_slug}_confirm_outcome',
          newAccountConfirmed: true,
          onNewOAuthAccount: onNewOAuthAccount,
        );
    }
  }

  Future<Response> _askForConfirmation(
    Request request, {
    required OidcIdentity identity,
    required String returnTo,
    required String? inviteId,
    required String? attemptId,
  }) async {
    await emitAuthOutcome(
      '${_slug}_callback_outcome',
      authOutcome: 'confirmation_required',
      authAttemptId: attemptId,
      authMethod: _slug,
      request: request,
    );
    return _confirmationPage(
      OidcConfirmationPayload(
        provider: _provider,
        identity: identity,
        formToken: _randomUrlSafe(16),
        returnTo: returnTo,
        inviteId: inviteId,
        authAttemptId: attemptId,
      ),
      ru: prefersRussianAuthPage(request.headers['accept-language']),
    );
  }

  /// Signs a verified [identity] in, creating its account when it has none.
  Future<Response> _completeSignIn(
    Request request, {
    required OidcIdentity identity,
    required String returnTo,
    required String? inviteId,
    required String? attemptId,
    required String outcomeEvent,
    required bool newAccountConfirmed,
    required Future<void> Function(String tx, String accountId)?
    onNewOAuthAccount,
  }) async {
    try {
      final resolved = await _oidcCase.complete(
        identity,
        type: _provider.credentialType,
        inviteId: inviteId,
        newAccountConfirmed: newAccountConfirmed,
      );
      if (resolved.isNewAccount && onNewOAuthAccount != null) {
        final returnUri = Uri.parse(returnTo);
        if ((returnUri.path, returnUri.queryParametersAll['tx']) case (
          '/oauth/authorize',
          [final tx],
        ) when Uuid.isValidUUID(fromString: tx)) {
          await onNewOAuthAccount(tx, resolved.accountId);
        }
      }
      final sessionToken = await _sessionCase.createSession(
        accountId: resolved.accountId,
        credentialId: resolved.credentialId,
      );
      final destination = destinationAfterOAuthCallback(
        returnTo: returnTo,
        publicOrigin: env.publicOrigin,
        isNewAccount: resolved.isNewAccount,
        requestLapsed: resolved.requestLapsed,
      );
      await emitAuthOutcome(
        outcomeEvent,
        authOutcome: resolved.isNewAccount ? 'success_new' : 'success_existing',
        authAttemptId: attemptId,
        authMethod: _slug,
        request: request,
      );
      final headers = withSetCookie(
        withSetCookie(
          {kHeaderCacheControl: kCacheControlNoStore},
          buildClearCookie(kCookieOAuthStateName),
        ),
        buildSetCookie(
          name: _sessionCase.sessionCookieName(),
          value: sessionToken,
          maxAgeSeconds: _sessionCase.sessionCookieMaxAge().inSeconds,
        ),
      );
      if (_shouldPreload(returnTo)) {
        return Response.ok(
          renderOAuthWarmupInterstitial(redirectUri: destination),
          headers: {
            ...headers,
            kHeaderContentType: 'text/html; charset=utf-8',
          },
        );
      }
      return Response.found(destination, headers: headers);
    } on OidcConfirmationRequiredException {
      return _askForConfirmation(
        request,
        identity: identity,
        returnTo: returnTo,
        inviteId: inviteId,
        attemptId: attemptId,
      );
    } on OidcInviteRequiredException {
      await emitAuthOutcome(
        outcomeEvent,
        authOutcome: 'invite_required',
        authAttemptId: attemptId,
        authMethod: _slug,
        request: request,
      );
      return _inviteRequiredPage(
        returnTo,
        ru: prefersRussianAuthPage(request.headers['accept-language']),
      );
    } catch (e, st) {
      _log.severe('${_provider.label} OAuth login callback failed', e, st);
      await emitAuthOutcome(
        outcomeEvent,
        authOutcome: 'unexpected_error',
        authAttemptId: attemptId,
        authMethod: _slug,
        request: request,
      );
      return _oauthStateError(reason: _authErrorFailed, returnTo: returnTo);
    }
  }

  /// Asks whether to create a profile; [payload] waits in a signed cookie.
  Response _confirmationPage(
    OidcConfirmationPayload payload, {
    required bool ru,
  }) => Response.ok(
    renderOidcConfirmationPage(
      providerLabel: _provider.label,
      action: '/api/auth/$_slug/confirm',
      formToken: payload.formToken,
      ru: ru,
    ),
    headers: withSetCookie(
      withSetCookie(
        {
          kHeaderContentType: 'text/html; charset=utf-8',
          kHeaderCacheControl: kCacheControlNoStore,
        },
        buildClearCookie(kCookieOAuthStateName),
      ),
      buildSetCookie(
        name: kCookieOidcConfirmationName,
        value: _oauthStateCodec.encodeConfirmation(payload),
        maxAgeSeconds: kOidcConfirmationExpiresIn,
      ),
    ),
  );

  /// The page a sign-in with [returnTo] was started from.
  String _signInOrigin(String returnTo) =>
      isOAuthReturnTo(returnTo) ? returnTo : _inviteOrLandingUrl(returnTo);

  /// The invite page in [returnTo], or the landing page.
  String _inviteOrLandingUrl(String returnTo) =>
      invitePageUrlFromReturnTo(
        returnTo: returnTo,
        publicOrigin: env.publicOrigin,
      ) ??
      publicLandingUrl(env.publicOrigin);

  bool _shouldPreload(String returnTo) =>
      env.oauthPreloadEnabled && !isOAuthReturnTo(returnTo);

  Response _inviteRequiredPage(String returnTo, {required bool ru}) => Response(
    403,
    body: renderAuthInviteRequiredPage(
      landingUrl: publicLandingUrl(env.publicOrigin),
      ru: ru,
      inviteUrl: invitePageUrlFromReturnTo(
        returnTo: returnTo,
        publicOrigin: env.publicOrigin,
      ),
      signIn: (
        provider: _provider,
        oauthReturnTo: isOAuthReturnTo(returnTo) ? returnTo : null,
      ),
    ),
    headers: withSetCookie(
      {
        kHeaderContentType: 'text/html; charset=utf-8',
        kHeaderCacheControl: kCacheControlNoStore,
      },
      buildClearCookie(kCookieOAuthStateName),
    ),
  );

  /// Friendly fail-closed response for a missing/mismatched OAuth state cookie:
  /// clears the (stale) state cookie and sends the user back to the landing page
  /// with `?auth_error=<reason>` so the start page can say what happened
  /// (#418). [reason] is always one of our own constants, never the provider's text.
  /// A sign-in started from an invite page ([returnTo] is `/invite/<code>`)
  /// goes back to that invite page instead, so the invite is not lost (#601).
  Response _oauthStateError({
    required String reason,
    String returnTo = '',
  }) {
    return Response.found(
      '${_inviteOrLandingUrl(returnTo)}?auth_error=$reason',
      headers: withSetCookie(
        {kHeaderCacheControl: kCacheControlNoStore},
        buildClearCookie(kCookieOAuthStateName),
      ),
    );
  }

  /// A failed callback (cancelled consent, failed token exchange, state
  /// mismatch, unexpected login error). A Settings link flow — the signed
  /// state cookie carries `linkAccountId` — returns to Sign-in methods with
  /// `linked=error` so the SPA shows its toast; anything else falls back to
  /// [_oauthStateError], back on the invite page the sign-in started from when
  /// there was one (#601). The cookie only picks which of our own pages to
  /// land on, so an unverified state is harmless here.
  Response _callbackFailure(
    Request request, {
    OAuthStatePayload? payload,
    String? reason,
  }) {
    final state =
        payload ??
        _decodeOwnState(readCookie(request, kCookieOAuthStateName) ?? '');
    final linkAccountId = state?.linkAccountId;
    if (linkAccountId == null || linkAccountId.isEmpty) {
      return _oauthStateError(
        reason: reason ?? _authErrorFailed,
        returnTo: state?.returnTo ?? '',
      );
    }
    return Response.found(
      _linkReturn('error'),
      headers: withSetCookie(
        {kHeaderCacheControl: kCacheControlNoStore},
        buildClearCookie(kCookieOAuthStateName),
      ),
    );
  }

  /// The signed state in [cookie], or null when it is unreadable or was issued
  /// for another provider (OAuth mix-up).
  OAuthStatePayload? _decodeOwnState(String cookie) {
    try {
      final state = _oauthStateCodec.decode(cookie);
      return state.provider == _provider ? state : null;
    } on OidcStateMismatchException {
      return null;
    }
  }

  Uri _callbackUri() {
    return Uri.parse(env.publicOrigin).replace(
      path: '/api/auth/$_slug/callback',
    );
  }

  /// Hash-routed Settings credentials destination with a `linked=<status>`
  /// flag the SPA reads to flash a toast and refresh the methods list.
  String _linkReturn(String status) {
    final origin = env.publicOrigin.endsWith('/')
        ? env.publicOrigin.substring(0, env.publicOrigin.length - 1)
        : env.publicOrigin;
    return '$origin/#/settings/sign-in-methods?linked=$status';
  }

  /// Short-lived (5 min) signed token binding this provider's link flow to one
  /// account.
  String _mintLinkToken(String accountId) =>
      JWT(
        {'purpose': _linkTokenPurpose, 'lacc': accountId},
        issuer: env.publicOrigin,
        audience: Audience.one(_linkTokenAudience),
      ).sign(
        env.privateKey,
        algorithm: JWTAlgorithm.EdDSA,
        expiresIn: const Duration(minutes: 5),
      );

  String? _verifyLinkToken(String? token) {
    if (token == null || token.isEmpty) return null;
    try {
      // Bind to this server (issuer) and the link-flow audience, so an
      // EdDSA-signed token minted for any other purpose cannot be replayed here.
      final map =
          JWT
                  .verify(
                    token,
                    env.publicKey,
                    issuer: env.publicOrigin,
                    audience: Audience.one(_linkTokenAudience),
                  )
                  .payload
              as Map<String, dynamic>;
      if (map['purpose'] != _linkTokenPurpose) return null;
      final lacc = map['lacc'] as String?;
      return (lacc == null || lacc.isEmpty) ? null : lacc;
    } catch (_) {
      return null;
    }
  }

  String get _linkTokenPurpose => '${_slug}_link';
  String get _linkTokenAudience => 'tentura:${_slug}_link';

  /// `?auth_error=` values the landing start page understands (#418).
  String get _authErrorCancelled => '${_slug}_cancelled';
  String get _authErrorFailed => '${_slug}_failed';

  static String _randomUrlSafe(int byteCount) => base64UrlEncode(
    List<int>.generate(byteCount, (_) => Random.secure().nextInt(256)),
  ).replaceAll('=', '');

  static String _codeChallenge(String verifier) => base64UrlEncode(
    sha256.convert(utf8.encode(verifier)).bytes,
  ).replaceAll('=', '');

  @override
  Future<Response> handler(Request request) =>
      throw UnsupportedError('use start/callback');
}
