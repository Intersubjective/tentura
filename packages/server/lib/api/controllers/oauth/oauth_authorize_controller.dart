import 'package:shelf_plus/shelf_plus.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/email_auth_peek.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/oauth_authorize_case.dart';
import 'package:tentura_server/domain/util/account_profile_util.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';

import '../../http/cookies.dart';
import '../../http/oauth_return_uri.dart';
import '../auth_email_controller.dart';
import 'oauth_authorize_page.dart';

final class OAuthAuthorizeController {
  const OAuthAuthorizeController(
    this._authorize,
    this._issuer,
    this._email, {
    required this._needInvite,
    required this._googleEnabled,
  });

  final OAuthAuthorizeCase _authorize;
  final Uri _issuer;
  final AuthEmailController _email;
  final bool _needInvite;
  final bool _googleEnabled;
  static final _s256Challenge = RegExp(r'^[A-Za-z0-9_-]{43}$');
  static final _emailAttemptId = RegExp(r'^E[0-9a-f]{12}$');
  static final _emailCode = RegExp(r'^[0-9]{6}$');
  static const _headers = {
    kHeaderCacheControl: kCacheControlNoStore,
    'Content-Security-Policy': "default-src 'self'; frame-ancestors 'none'",
    'X-Frame-Options': 'DENY',
    'Referrer-Policy': 'no-referrer',
  };
  static final _pageHeaders = {
    ..._headers,
    'Content-Security-Policy':
        "${_headers['Content-Security-Policy']}; "
        "style-src 'sha256-$oauthAuthorizeStyleHash'",
    kHeaderContentType: 'text/html; charset=utf-8',
  };

  Future<Response> get(Request request) async {
    final fields = _fields(request.url);
    if (fields == null) return _invalidRequest();
    final session = readCookie(request, kCookieSessionName);
    final tx = fields['tx'];
    if (tx != null) {
      final newAccount = fields['new'] == '1';
      if (fields.length != (newAccount ? 2 : 1) ||
          !Uuid.isValidUUID(fromString: tx)) {
        return _invalidRequest();
      }
      return _page(
        request,
        await _authorize.resume(tx, session, showProfileSetup: newAccount),
      );
    }

    if (fields['response_type'] != 'code' ||
        fields['code_challenge_method'] != 'S256') {
      return _invalidRequest();
    }
    final clientId = fields['client_id'];
    final redirectUri = fields['redirect_uri'];
    final challenge = fields['code_challenge'];
    final scope = fields['scope'];
    final resource = Uri.tryParse(fields['resource'] ?? '');
    if (clientId == null ||
        clientId.isEmpty ||
        redirectUri == null ||
        challenge == null ||
        !_s256Challenge.hasMatch(challenge) ||
        resource == null) {
      return _invalidRequest();
    }

    final page = await _authorize.begin(
      clientId: clientId,
      redirectUri: redirectUri,
      state: fields['state'] ?? '',
      codeChallenge: challenge,
      resource: resource,
      scopes: scope == null ? null : _scopes(scope),
      sessionToken: session,
    );
    return _page(request, page);
  }

  Response _page(
    Request request,
    OAuthAuthorizePage? page, {
    String? attemptId,
    OAuthEmailFeedback? feedback,
    OAuthProfileFeedback? profileFeedback,
  }) {
    if (page == null) return _invalidRequest();
    final language = request.headers['accept-language'];
    final preferred = language?.split(',').first.split(';').first.trim();
    final ru = preferred?.toLowerCase().split('-').first == 'ru';
    return Response.ok(
      renderOAuthAuthorizePage(
        page,
        ru: ru,
        needInvite: _needInvite,
        googleEnabled: _googleEnabled,
        attemptId: attemptId,
        feedback: feedback,
        profileFeedback: profileFeedback,
      ),
      headers: _pageHeaders,
    );
  }

  bool _isSameOrigin(Request request, {bool browserForm = false}) {
    final origin = request.headers['origin'];
    // Referrer-Policy: no-referrer makes a browser form navigation send
    // Origin: null. Use the browser's Fetch Metadata for those forms.
    if (origin != null && !(browserForm && origin == 'null')) {
      return origin == _issuer.origin;
    }
    return request.headers['sec-fetch-site'] == 'same-origin';
  }

  Future<Response> startEmail(Request request) async {
    if (!_isSameOrigin(request, browserForm: true)) return _refused();
    final fields = await _postedFields(request);
    final tx = fields?['tx'];
    if (fields == null || tx == null || !Uuid.isValidUUID(fromString: tx)) {
      return _invalidRequest();
    }
    final page = await _authorize.resume(
      tx,
      readCookie(request, kCookieSessionName),
    );
    if (page == null) return _invalidRequest();
    if (page.step is! OAuthSignIn) return _page(request, page);
    final result = await _email.startForOAuth(
      request,
      tx: tx,
      email: fields['email'] ?? '',
      inviteCode: fields['inviteCode']?.trim(),
    );
    // As on the app's start route, an accepted address gets the same response
    // whether delivery is possible or the invite and rate gates suppress it.
    return result.outcome == EmailAuthStartOutcome.invalidFormat
        ? _page(request, page, feedback: OAuthEmailFeedback.invalidEmail)
        : _page(request, page, attemptId: result.correlationId);
  }

  Future<Response> confirmEmailCode(Request request) async {
    if (!_isSameOrigin(request, browserForm: true)) return _refused();
    final fields = await _postedFields(request);
    final tx = fields?['tx'];
    final attemptId = fields?['attemptId'];
    final code = fields?['code'];
    if (tx == null ||
        !Uuid.isValidUUID(fromString: tx) ||
        attemptId == null ||
        !_emailAttemptId.hasMatch(attemptId)) {
      return _invalidRequest();
    }
    final page = await _authorize.resume(tx, null);
    if (page == null) return _invalidRequest();
    if (code != null && _emailCode.hasMatch(code)) {
      try {
        final response = await _email.confirmOAuthCode(
          tx: tx,
          attemptId: attemptId,
          code: code,
        );
        if (response != null) return response;
      } on InvitationWrongException {
        // An invite can expire or be used while this email is in flight.
      } on OidcInviteRequiredException {
        // The email may no longer be registered when invites are required.
      }
    }
    return _page(
      request,
      page,
      attemptId: attemptId,
      feedback: OAuthEmailFeedback.codeRefused,
    );
  }

  Future<Response> saveProfile(Request request) async {
    final session = readCookie(request, kCookieSessionName);
    if (!_isSameOrigin(request, browserForm: true) ||
        session == null ||
        session.isEmpty) {
      return _refused();
    }
    final fields = await _postedFields(request);
    final tx = fields?['tx'];
    final csrf = fields?['csrf'];
    if (fields == null || tx == null || !Uuid.isValidUUID(fromString: tx)) {
      return _invalidRequest();
    }
    if (csrf == null || csrf.isEmpty) return _refused();

    final name = normalizeAccountDisplayName(fields['displayName']);
    final discoverability = switch (fields['discoverability']) {
      'true' => true,
      'false' => false,
      _ => null,
    };
    if (name == null ||
        name == kNewMemberDisplayName ||
        discoverability == null) {
      final page = await _authorize.resume(tx, session, showProfileSetup: true);
      if (page?.step is! OAuthProfileSetup) return _refused();
      return _page(
        request,
        page,
        profileFeedback: name == null || name == kNewMemberDisplayName
            ? OAuthProfileFeedback.invalidDisplayName
            : OAuthProfileFeedback.missingDiscoverability,
      );
    }
    final saved = await _authorize.saveProfile(
      tx: tx,
      sessionToken: session,
      csrf: csrf,
      displayName: name,
      discoverability: discoverability,
    );
    return saved
        ? Response.seeOther(oauthAuthorizeReturnTo(tx), headers: _headers)
        : _refused();
  }

  static Future<Map<String, String>?> _postedFields(
    Request request, {
    bool allowRepeatedScope = false,
  }) async {
    final mediaType = request.headers['content-type']?.split(';').first.trim();
    if (mediaType?.toLowerCase() != 'application/x-www-form-urlencoded') {
      return null;
    }
    try {
      return _fields(
        Uri(query: await request.readAsString()),
        allowRepeatedScope: allowRepeatedScope,
      );
    } on FormatException {
      return null;
    }
  }

  Future<Response> decision(Request request) async {
    final session = readCookie(request, kCookieSessionName);
    if (!_isSameOrigin(request) || session == null || session.isEmpty) {
      return _refused();
    }
    final fields = await _postedFields(request, allowRepeatedScope: true);
    if (fields == null) return _invalidRequest();
    final tx = fields['tx'];
    final csrf = fields['csrf'];
    if (tx == null || !Uuid.isValidUUID(fromString: tx)) {
      return _invalidRequest();
    }
    if (csrf == null || csrf.isEmpty) return _refused();

    OAuthApproval? approval;
    switch (fields['decision']) {
      case 'approve':
        final policy = _policy(fields);
        if (policy == null) return _invalidRequest();
        approval = (scopes: _scopes(fields['scope'] ?? ''), policy: policy);
      case 'deny':
        break;
      case 'switch_account':
        final switched = await _authorize.switchAccount(
          tx: tx,
          sessionToken: session,
          csrf: csrf,
        );
        if (!switched) return _refused();
        return Response(
          303,
          headers: withSetCookie(
            {
              ..._headers,
              'location': oauthAuthorizeReturnTo(tx),
            },
            buildClearCookie(kCookieSessionName),
          ),
        );
      default:
        return _invalidRequest();
    }
    final result = await _authorize.decide(
      tx: tx,
      sessionToken: session,
      csrf: csrf,
      approval: approval,
    );
    if (result == null) return _refused();

    final redirect = Uri.parse(result.redirectUri);
    final code = result.code;
    final oauthQuery = Uri(
      queryParameters: {
        if (code == null) 'error': 'access_denied' else 'code': code,
        'state': result.state,
        'iss': _issuer.origin,
      },
    ).query;
    return Response.found(
      redirect.replace(
        query: [
          if (redirect.query.isNotEmpty) redirect.query,
          oauthQuery,
        ].join('&'),
      ),
      headers: _headers,
    );
  }

  static AgentGrantPolicy? _policy(Map<String, String> fields) {
    final confirm = AgentConfirmMode.values
        .where((mode) => mode.value == fields['confirm_mode'])
        .firstOrNull;
    final admission = AgentAdmissionMode.values
        .where((mode) => mode.value == fields['admission_mode'])
        .firstOrNull;
    final rawBudget = fields['daily_outward_budget'];
    final budget = int.tryParse(rawBudget ?? '', radix: 10);
    if (confirm == null ||
        admission == null ||
        (budget == null ? rawBudget != 'unlimited' : budget < 0)) {
      return null;
    }
    return (
      confirmMode: confirm,
      admissionMode: admission,
      dailyOutwardBudget: budget,
    );
  }

  static Map<String, String>? _fields(
    Uri uri, {
    bool allowRepeatedScope = false,
  }) {
    final Map<String, List<String>> values;
    try {
      values = uri.queryParametersAll;
    } on FormatException {
      return null;
    }
    for (final entry in values.entries) {
      if ((entry.value.length != 1 &&
              !(allowRepeatedScope && entry.key == 'scope')) ||
          entry.value.any((value) => value.contains('\u0000'))) {
        return null;
      }
    }
    return values.map((name, value) => MapEntry(name, value.join(' ')));
  }

  static List<String> _scopes(String value) =>
      value.split(' ').where((scope) => scope.isNotEmpty).toSet().toList();

  static Response _invalidRequest() =>
      Response.badRequest(body: 'invalid_request', headers: _headers);

  static Response _refused() => Response.forbidden(
    'authorization refused',
    headers: {..._headers, kHeaderContentType: 'text/plain; charset=utf-8'},
  );
}
