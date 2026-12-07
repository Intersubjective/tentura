import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/oauth_authorize_case.dart';

import '../../http/cookies.dart';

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

  Future<Response> get(Request request) async {
    final fields = _fields(request.url);
    if (fields == null ||
        fields['response_type'] != 'code' ||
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

    final transaction = await _authorize.begin(
      clientId: clientId,
      redirectUri: redirectUri,
      state: fields['state'] ?? '',
      codeChallenge: challenge,
      resource: resource,
      scopes: scope == null ? null : _scopes(scope),
      sessionToken: readCookie(request, kCookieSessionName),
    );
    if (transaction == null) return _invalidRequest();

    return Response.ok(
      jsonEncode({'tx': transaction.tx, 'csrf': ?transaction.csrf}),
      headers: {..._headers, kHeaderContentType: kContentApplicationJson},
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
      fields = _fields(Uri(query: await request.readAsString()));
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

  static Map<String, String>? _fields(Uri uri) {
    final Map<String, List<String>> values;
    try {
      values = uri.queryParametersAll;
    } on FormatException {
      return null;
    }
    if (values.values.any(
      (value) => value.length != 1 || value.single.contains('\u0000'),
    )) {
      return null;
    }
    return values.map((name, value) => MapEntry(name, value.single));
  }

  static List<String> _scopes(String value) =>
      value.split(' ').where((scope) => scope.isNotEmpty).toSet().toList();

  static Response _invalidRequest() =>
      Response.badRequest(body: 'invalid_request', headers: _headers);

  static Response _refused() =>
      Response.forbidden('authorization refused', headers: _headers);
}
