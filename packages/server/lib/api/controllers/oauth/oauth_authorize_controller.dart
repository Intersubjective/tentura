import 'package:shelf_plus/shelf_plus.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/oauth_authorize_case.dart';

import '../../http/cookies.dart';
import 'oauth_authorize_page.dart';

final class OAuthAuthorizeController {
  const OAuthAuthorizeController(this._authorize, this._issuer);

  final OAuthAuthorizeCase _authorize;
  final Uri _issuer;
  static final _s256Challenge = RegExp(r'^[A-Za-z0-9_-]{43}$');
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
      if (fields.length != 1 || !Uuid.isValidUUID(fromString: tx)) {
        return _invalidRequest();
      }
      return _page(request, await _authorize.resume(tx, session));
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

  static Response _page(Request request, OAuthAuthorizePage? page) {
    if (page == null) return _invalidRequest();
    final language = request.headers['accept-language'];
    final preferred = language?.split(',').first.split(';').first.trim();
    final ru = preferred?.toLowerCase().split('-').first == 'ru';
    return Response.ok(
      renderOAuthAuthorizePage(page, ru: ru),
      headers: _pageHeaders,
    );
  }

  Future<Response> decision(Request request) async {
    final origin = request.headers['origin'];
    final sameOrigin = origin == null
        ? request.headers['sec-fetch-site'] == 'same-origin'
        : origin == _issuer.origin;
    final session = readCookie(request, kCookieSessionName);
    if (!sameOrigin || session == null || session.isEmpty) return _refused();

    final mediaType = request.headers['content-type']?.split(';').first.trim();
    if (mediaType?.toLowerCase() != 'application/x-www-form-urlencoded') {
      return _invalidRequest();
    }

    final Map<String, String>? fields;
    try {
      fields = _fields(
        Uri(query: await request.readAsString()),
        allowRepeatedScope: true,
      );
    } on FormatException {
      return _invalidRequest();
    }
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
              'location': Uri(
                path: '/oauth/authorize',
                queryParameters: {'tx': tx},
              ).toString(),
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

  static Response _refused() =>
      Response.forbidden('authorization refused', headers: _headers);
}
