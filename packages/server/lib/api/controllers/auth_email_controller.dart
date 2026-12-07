import 'dart:convert';
import 'dart:math';

import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura_server/api/http/cookies.dart';
import 'package:tentura_server/api/http/auth_invite_required_page.dart';
import 'package:tentura_server/api/http/email_auth_failure_page.dart';
import 'package:tentura_server/api/http/json_body.dart';
import 'package:tentura_server/api/http/oauth_return_uri.dart';
import 'package:tentura_server/app/sentry/auth_telemetry.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/email_auth_peek.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/email_auth_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';

import '_base_controller.dart';

final _log = Logger('AuthEmailController');

@Injectable(order: 3)
final class AuthEmailController extends BaseController {
  const AuthEmailController(
    super.env,
    this._emailAuthCase,
    this._sessionCase,
  );

  final EmailAuthCase _emailAuthCase;
  final SessionCase _sessionCase;

  static final _requestIdPattern = RegExp(r'^B[0-9a-f]{12}$');

  /// `POST /api/v2/auth/email/start`
  Future<Response> start(Request request) async {
    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }
    final email = body['email'] as String? ?? '';
    final inviteCode = body['inviteCode'] as String?;
    final result = await _runEmailStart(
      request,
      email: email,
      inviteCode: inviteCode,
    );
    // The format check runs before any rate limit or account lookup, so this
    // answer reveals nothing about which accounts exist (#385).
    if (result.outcome == EmailAuthStartOutcome.invalidFormat) {
      return Response.badRequest(
        body: jsonEncode({'ok': false, 'error': 'invalid_email'}),
        headers: {
          kHeaderContentType: kContentApplicationJson,
          kHeaderCacheControl: kCacheControlNoStore,
        },
      );
    }
    return Response.ok(
      jsonEncode({'ok': true, 'attemptId': result.correlationId}),
      headers: {
        kHeaderContentType: kContentApplicationJson,
        kHeaderCacheControl: kCacheControlNoStore,
      },
    );
  }

  /// `POST /api/v2/auth/email/test-login` — dev/staging QA immediate sign-in.
  Future<Response> testLogin(Request request) async {
    if (!env.isQaSimpleLoginEnabled) {
      return Response.notFound(null);
    }

    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }
    final email = body['email'] as String? ?? '';
    final inviteCode = body['inviteCode'] as String?;
    final normalized = normalizeAuthEmail(email);
    if (!isValidAuthEmailFormat(normalized) ||
        !env.isQaEmailDomain(normalized)) {
      return Response.badRequest(body: 'invalid QA email');
    }

    try {
      final result = await _emailAuthCase.qaTestLogin(
        normalizedEmail: normalized,
        inviteCode: inviteCode,
      );
      final redirectUrl = _redirectAfterVerify(
        inviteCode,
        requestLapsed: result.requestLapsed,
        requestId: _inviteRequestId(request, inviteCode),
      );
      return Response.ok(
        jsonEncode({
          'ok': true,
          'immediate': true,
          'redirectUrl': redirectUrl,
          'isNewAccount': result.isNewAccount,
          'requestLapsed': ?result.requestLapsed,
        }),
        headers: withSetCookie(
          {
            kHeaderContentType: kContentApplicationJson,
            kHeaderCacheControl: kCacheControlNoStore,
          },
          buildSetCookie(
            name: _sessionCase.sessionCookieName(),
            value: result.sessionToken,
            maxAgeSeconds: _sessionCase.sessionCookieMaxAge().inSeconds,
          ),
        ),
      );
    } on InvitationWrongException catch (e) {
      return _testLoginInviteFailure(e);
    } on IdNotFoundException catch (e, st) {
      if (_looksLikeInviteFailure(e)) return _testLoginInviteFailure(e);
      _log.severe('qa test login failed', e, st);
      return Response.internalServerError(body: 'test login failed');
    } catch (e, st) {
      _log.severe('qa test login failed', e, st);
      return Response.internalServerError(body: 'test login failed');
    }
  }

  Future<EmailAuthStartResult> startForOAuth(
    Request request, {
    required String tx,
    required String email,
    String? inviteCode,
  }) => _runEmailStart(
    request,
    email: email,
    inviteCode: inviteCode,
    oauthTxId: tx,
  );

  Future<Response?> confirmOAuthCode({
    required String tx,
    required String attemptId,
    required String code,
  }) async {
    final login = await _emailAuthCase.confirmCode(
      oauthTxId: tx,
      emailTransactionId: attemptId,
      code: code,
    );
    return login == null ? null : _loginResponse(login);
  }

  /// A used, expired or unknown invite on the page is an expected answer
  /// (409 + reason), not a 500 the landing reports to Sentry (#788).
  Response _testLoginInviteFailure(ExceptionBase e) {
    final error = switch (_inviteFailureReason(e)) {
      InvitationWrongReason.expired => 'invite_expired',
      InvitationWrongReason.used => 'invite_used',
      InvitationWrongReason.invalid => 'invite_invalid',
    };
    return Response(
      409,
      body: jsonEncode({'error': error}),
      headers: {
        kHeaderContentType: kContentApplicationJson,
        kHeaderCacheControl: kCacheControlNoStore,
      },
    );
  }

  /// `POST /api/v2/auth/email/link/start` (Bearer) — add an email to the
  /// authenticated account. Unlike `/start` this bypasses the invite-only
  /// unregistered-email gate (the caller is already authenticated).
  Future<Response> linkStart(Request request) async {
    final jwt = request.context[kContextJwtKey] as JwtEntity?;
    if (jwt == null || jwt.sub.isEmpty) {
      return Response.unauthorized(null);
    }
    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }
    final email = body['email'] as String? ?? '';
    await _runEmailStart(
      request,
      email: email,
      linkAccountId: jwt.sub,
    );
    return Response.ok(
      jsonEncode({'ok': true}),
      headers: {
        kHeaderContentType: kContentApplicationJson,
        kHeaderCacheControl: kCacheControlNoStore,
      },
    );
  }

  /// `GET /auth/email/verify?t=...` — render confirmation only (scanner-safe).
  Future<Response> verifyGet(Request request) async {
    final token = request.url.queryParameters['t'] ?? '';
    if (token.isEmpty) {
      return _html(
        400,
        renderEmailAuthMissingPage(landingUrl: _landingUrl),
      );
    }
    final peek = await _emailAuthCase.peek(
      _parseEmailAuthLinkToken(token).token,
    );
    return switch (peek.status) {
      EmailAuthTokenStatus.valid => _html(
        200,
        renderEmailAuthConfirmPage(token: token, isLink: peek.isLink),
      ),
      EmailAuthTokenStatus.expired => _html(
        410,
        renderEmailAuthExpiredPage(
          landingUrl: _landingUrl,
          ttlMinutes: env.emailAuthTtl.inMinutes,
          inviteCode: peek.inviteCode,
        ),
      ),
      EmailAuthTokenStatus.consumed => _html(
        410,
        renderEmailAuthAlreadyUsedPage(
          landingUrl: _landingUrl,
          inviteCode: peek.inviteCode,
        ),
      ),
      EmailAuthTokenStatus.missing => _html(
        400,
        renderEmailAuthMissingPage(landingUrl: _landingUrl),
      ),
    };
  }

  /// `POST /auth/email/verify` — user-confirmed sign-in (consumes token last).
  Future<Response> verifyPost(Request request) async {
    final linkToken = await _readFormToken(request);
    final (:token, :requestId) = _parseEmailAuthLinkToken(linkToken);
    if (token.isEmpty) {
      return _html(
        400,
        renderEmailAuthMissingPage(landingUrl: _landingUrl),
      );
    }
    String? inviteCodeForRecovery;
    try {
      final peek = await _emailAuthCase.peek(token);
      inviteCodeForRecovery = peek.inviteCode;
      final outcome = await _emailAuthCase.confirm(token);
      return switch (outcome) {
        final EmailAuthLoginConfirmed login => _loginResponse(
          login,
          requestId: requestId,
        ),
        EmailAuthLinkConfirmed() => _html(
          200,
          renderEmailLinkedSuccessPage(),
        ),
      };
    } on EmailAuthTokenExpiredException {
      return _html(
        410,
        renderEmailAuthExpiredPage(
          landingUrl: _landingUrl,
          ttlMinutes: env.emailAuthTtl.inMinutes,
          inviteCode: inviteCodeForRecovery,
        ),
      );
    } on EmailAuthTokenAlreadyUsedException {
      return _html(
        410,
        renderEmailAuthAlreadyUsedPage(
          landingUrl: _landingUrl,
          inviteCode: inviteCodeForRecovery,
        ),
      );
    } on EmailAuthTokenMissingException {
      return _html(
        400,
        renderEmailAuthMissingPage(landingUrl: _landingUrl),
      );
    } on CredentialConflictException {
      return _html(409, renderEmailLinkConflictPage());
    } on ContactConflictException {
      return _html(409, renderEmailLinkConflictPage());
    } on OidcInviteRequiredException {
      return _inviteRequiredPage();
    } on InvitationWrongException catch (e) {
      return _inviteFailurePage(e, inviteCodeForRecovery);
    } on IdNotFoundException catch (e) {
      if (_looksLikeInviteFailure(e)) {
        return _inviteFailurePage(e, inviteCodeForRecovery);
      }
      return _internalPage(e, null, linkToken);
    } on AmbiguousIdentityException {
      return _html(
        409,
        renderEmailAuthAmbiguousIdentityPage(landingUrl: _landingUrl),
      );
    } catch (e, st) {
      return _internalPage(e, st, linkToken);
    }
  }

  /// The typed reason when the repository gave one; otherwise (an
  /// [IdNotFoundException] from an older path) read from the description.
  InvitationWrongReason _inviteFailureReason(Object e) {
    if (e is InvitationWrongException &&
        e.reason != InvitationWrongReason.invalid) {
      return e.reason;
    }
    final desc = e is ExceptionBase ? e.description : e.toString();
    final lower = desc.toLowerCase();
    if (lower.contains('expired')) return InvitationWrongReason.expired;
    if (lower.contains('already used') || lower.contains('consumed')) {
      return InvitationWrongReason.used;
    }
    return InvitationWrongReason.invalid;
  }

  Response _inviteFailurePage(Object e, String? inviteCode) {
    final reason = _inviteFailureReason(e);
    if (reason == InvitationWrongReason.expired) {
      return _html(
        409,
        renderEmailAuthInviteExpiredPage(
          landingUrl: _landingUrl,
          inviteCode: inviteCode,
        ),
      );
    }
    if (reason == InvitationWrongReason.used) {
      return _html(
        409,
        renderEmailAuthInviteUsedPage(
          landingUrl: _landingUrl,
          inviteCode: inviteCode,
        ),
      );
    }
    return _html(
      409,
      renderEmailAuthInviteInvalidPage(
        landingUrl: _landingUrl,
        inviteCode: inviteCode,
      ),
    );
  }

  bool _looksLikeInviteFailure(IdNotFoundException e) {
    final desc = e.description.toLowerCase();
    return desc.contains('invite') || desc.startsWith('id not found: [i');
  }

  Response _internalPage(Object e, StackTrace? st, String retryToken) {
    final traceId = _newTraceId();
    _log.severe('email auth confirm failed [$traceId]', e, st);
    final debug = env.isDebugModeOn
        ? '${e.runtimeType}: $e${st == null ? '' : '\n$st'}'
        : null;
    return _html(
      500,
      renderEmailAuthInternalPage(
        traceId: traceId,
        debugDetails: debug,
        retryToken: retryToken,
      ),
    );
  }

  String _newTraceId() {
    final bytes = List<int>.generate(8, (_) => Random.secure().nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<String> _readFormToken(Request request) async {
    final contentType = request.headers['content-type'] ?? '';
    if (contentType.contains('application/x-www-form-urlencoded') ||
        contentType.contains('multipart/form-data')) {
      try {
        final params = Uri.splitQueryString(await request.body.asString);
        return params['t'] ?? '';
      } catch (_) {
        return '';
      }
    }
    final token = (await readJsonObject(request))?['t'];
    return token is String ? token : '';
  }

  Response _html(int status, String body) => Response(
    status,
    body: body,
    headers: {
      kHeaderContentType: 'text/html; charset=utf-8',
      kHeaderCacheControl: kCacheControlNoStore,
    },
  );

  Response _inviteRequiredPage() => Response(
    403,
    body: renderAuthInviteRequiredPage(
      landingUrl: publicLandingUrl(env.publicOrigin),
    ),
    headers: {
      kHeaderContentType: 'text/html; charset=utf-8',
      kHeaderCacheControl: kCacheControlNoStore,
    },
  );

  String get _landingUrl => publicLandingUrl(env.publicOrigin);

  Response _loginResponse(EmailAuthLoginConfirmed login, {String? requestId}) {
    final oauthTxId = login.oauthTxId;
    return Response.found(
      oauthTxId == null
          ? _redirectAfterVerify(
              login.inviteCode,
              requestLapsed: login.requestLapsed,
              requestId: requestId,
            )
          : oauthAuthorizeReturnTo(oauthTxId),
      headers: withSetCookie(
        {kHeaderCacheControl: kCacheControlNoStore},
        buildSetCookie(
          name: _sessionCase.sessionCookieName(),
          value: login.sessionToken,
          maxAgeSeconds: _sessionCase.sessionCookieMaxAge().inSeconds,
        ),
      ),
    );
  }

  String _redirectAfterVerify(
    String? inviteCode, {
    required bool? requestLapsed,
    String? requestId,
  }) => destinationAfterOAuthCallback(
    returnTo: inviteCode == null || inviteCode.isEmpty
        ? ''
        : Uri.parse(env.publicOrigin)
              .replace(
                path: '/invite/$inviteCode',
                queryParameters: {'r': ?requestId},
              )
              .toString(),
    publicOrigin: env.publicOrigin,
    isNewAccount: requestLapsed != null,
    requestLapsed: requestLapsed,
  );

  Future<EmailAuthStartResult> _runEmailStart(
    Request request, {
    required String email,
    String? inviteCode,
    String? linkAccountId,
    String? attemptId,
    String? oauthTxId,
  }) async {
    final result = await _emailAuthCase.start(
      email: email,
      inviteCode: inviteCode,
      requestId: _inviteRequestId(request, inviteCode),
      linkAccountId: linkAccountId,
      ipFingerprint: _clientIp(request),
      userAgentFingerprint: request.headers['user-agent'] ?? '',
      attemptId: attemptId,
      oauthTxId: oauthTxId,
    );
    await emitEmailStartOutcome(
      request: request,
      authOutcome: result.outcome.tag,
      correlationId: result.correlationId,
    );
    return result;
  }

  String? _inviteRequestId(Request request, String? inviteCode) {
    final raw = request.headers['referer'];
    if (inviteCode == null || inviteCode.isEmpty || raw == null) return null;
    final referer = Uri.tryParse(raw);
    final origin = Uri.parse(env.publicOrigin);
    if (referer == null ||
        referer.scheme != origin.scheme ||
        referer.authority != origin.authority ||
        referer.path != '/invite/$inviteCode') {
      return null;
    }
    try {
      return _parseRequestId(referer.queryParameters['r']);
    } on FormatException {
      return null;
    }
  }

  static String? _parseRequestId(String? value) =>
      value != null && _requestIdPattern.hasMatch(value) ? value : null;

  /// The suffix is a navigation hint. The opaque credential is verified by
  /// email auth, and invite preview authorizes the Request independently.
  static ({String token, String? requestId}) _parseEmailAuthLinkToken(
    String value,
  ) {
    final separator = value.indexOf('.');
    if (separator <= 0) return (token: value, requestId: null);
    final requestId = _parseRequestId(value.substring(separator + 1));
    if (requestId == null) return (token: value, requestId: null);
    return (token: value.substring(0, separator), requestId: requestId);
  }

  // Used only as a rate-limit fingerprint for email-OTP start.
  //
  // SECURITY / DEPLOYMENT ASSUMPTION: `X-Forwarded-For` is client-controllable
  // unless a trusted reverse proxy normalizes it. Taking the LAST entry is the
  // defensive choice only when the immediate upstream is a trusted proxy that
  // appends the real client IP (and clients cannot reach this app directly).
  // The app cannot validate this itself — the deployment MUST terminate at a
  // proxy that strips/overwrites inbound XFF; otherwise an attacker can rotate
  // a forged header to bypass the per-IP throttle. If a deployment exposes the
  // app without such a proxy, gate this behind a trusted-proxy config and fall
  // back to the connection IP. Tracked as a deployment hardening item.
  static String _clientIp(Request request) {
    final forwarded = request.headers['x-forwarded-for'];
    if (forwarded != null && forwarded.isNotEmpty) {
      return forwarded.split(',').last.trim();
    }
    return 'unknown';
  }

  @override
  Future<Response> handler(Request request) =>
      throw UnsupportedError('use start/verifyGet/verifyPost');
}
