import 'dart:convert';
import 'dart:math' as math;

import 'package:injectable/injectable.dart';

import '../entity/agent_auth.dart';
import '../entity/agent_redirect_uris.dart';
import '../port/agent_auth_repository_port.dart';
import '../port/cimd_document_fetcher.dart';
import '../port/oauth_rate_limiter_port.dart';

@Injectable(env: [Environment.dev, Environment.prod])
final class CimdClientResolver {
  CimdClientResolver(
    this._clients,
    this._fetcher, {
    DateTime Function()? clock,
    this._rateLimiter,
  }) : _clock = clock ?? DateTime.timestamp;

  @FactoryMethod()
  CimdClientResolver.create(
    AgentAuthRepositoryPort clients,
    CimdDocumentFetcher fetcher,
    OAuthRateLimiterPort rateLimiter,
  ) : this(clients, fetcher, rateLimiter: rateLimiter);

  static const _byteCap = 64 * 1024;
  static const _maxFreshness = Duration(days: 1);
  static final _invalidUriCharacters = RegExp(r'[\s\x00-\x1f\x7f\\]');
  static final _maxAge = RegExp(r'^max-age\s*=\s*(?:"([0-9]+)"|([0-9]+))$');
  static final _directives = RegExp(r'(?:[^,"]|"(?:[^"\\]|\\.)*")+');

  final AgentAuthRepositoryPort _clients;
  final CimdDocumentFetcher _fetcher;
  final OAuthRateLimiterPort? _rateLimiter;
  final DateTime Function() _clock;

  Future<CimdClient?> resolve(
    String clientId, {
    String clientIp = 'unknown',
  }) async {
    final url = _httpsUrl(clientId);
    if (url == null) return null;

    final now = _clock();
    final cached = await _clients.readCachedCimdClient(clientId, at: now);
    if (cached != null) return cached;

    Future<CimdDocument?> fetch() => _fetcher.fetch(url, byteCap: _byteCap);
    final limits = _rateLimiter;
    final document = await (limits == null
        ? fetch()
        : limits.withCimdFetch(clientIp, fetch));
    if (document == null) return null;
    final client = _parseClient(clientId, url, document);
    if (client == null) return null;

    final saved = await _clients.saveCimdClient(
      client,
      expiresAt: now.add(_freshness(document)),
    );
    return saved ? client : null;
  }

  static CimdClient? _parseClient(
    String clientId,
    Uri url,
    CimdDocument document,
  ) {
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(document.bytes));
    } on FormatException {
      return null;
    }
    if (body is! Map<String, Object?> ||
        body['client_id'] != clientId ||
        !_offersPublicAuth(body)) {
      return null;
    }

    final name = body['client_name'];
    final redirectUris = AgentRedirectUris.tryParse(body['redirect_uris']);
    final logo = _httpsUrl(body['logo_uri']);
    if (name is! String ||
        !isValidAgentClientName(name) ||
        redirectUris == null ||
        (logo == null && body.containsKey('logo_uri'))) {
      return null;
    }

    return (
      id: clientId,
      name: name,
      redirectUris: redirectUris,
      logoUri: logo,
      verified: _isClaudeOrigin(url) && _isClaudeOrigin(document.url),
    );
  }

  static bool _offersPublicAuth(Map<String, Object?> body) {
    if (body['token_endpoint_auth_method'] == 'none') return true;
    final methods = body['token_endpoint_auth_methods_supported'];
    return methods is List<Object?> &&
        methods.every((method) => method is String) &&
        methods.contains('none');
  }

  static bool _isClaudeOrigin(Uri url) =>
      url.scheme == 'https' && url.host == 'claude.ai' && url.port == 443;

  static Uri? _httpsUrl(Object? raw) {
    if (raw is! String || _invalidUriCharacters.hasMatch(raw)) return null;
    try {
      final url = Uri.parse(raw);
      if (url.scheme != 'https' ||
          url.host.isEmpty ||
          url.host.contains('%') ||
          url.authority.contains('@') ||
          url.hasFragment ||
          url.port < 1 ||
          url.port > 65535) {
        return null;
      }
      return url;
    } on FormatException {
      return null;
    }
  }

  static Duration _freshness(CimdDocument document) {
    int? maxAge;
    for (final header in document.cacheControl) {
      for (final entry in _directives.allMatches(header)) {
        final directive = entry[0]?.trim().toLowerCase() ?? '';
        final name = directive.split('=').first.trim();
        if (const {'no-cache', 'no-store', 'private'}.contains(name)) {
          return Duration.zero;
        }
        if (name != 'max-age') continue;
        if (maxAge != null) return Duration.zero;
        final match = _maxAge.firstMatch(directive);
        maxAge = int.tryParse(match?.group(1) ?? match?.group(2) ?? '');
        if (maxAge == null) return Duration.zero;
      }
    }
    if (maxAge == null) return Duration.zero;

    final ages = document.age;
    final age = ages.isEmpty
        ? 0
        : (ages.length == 1 ? int.tryParse(ages.single.trim()) : null);
    if (age == null || age < 0 || age >= maxAge) return Duration.zero;
    return Duration(
      seconds: math.min(maxAge - age, _maxFreshness.inSeconds),
    );
  }
}
