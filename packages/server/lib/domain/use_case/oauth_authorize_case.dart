import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../entity/agent_auth.dart';
import '../port/agent_auth_repository_port.dart';
import '../port/mutating_unit_of_work_port.dart';
import 'agent_resource_registry.dart';
import 'cimd_client_resolver.dart';
import 'session_case.dart';

typedef OAuthApproval = ({List<String> scopes, AgentGrantPolicy policy});
typedef OAuthAuthorizePage = ({String tx, OAuthConsentDetails? consent});
typedef OAuthConsentDetails = ({
  String csrf,
  String clientName,
  bool verified,
  List<String> scopes,
});

final class OAuthAuthorizeCase {
  const OAuthAuthorizeCase(
    this._repository,
    this._resources,
    this._cimd,
    this._sessions,
    this._unitOfWork, {
    required this._termsVersion,
  });

  final AgentAuthRepositoryPort _repository;
  final AgentResourceRegistry _resources;
  final CimdClientResolver _cimd;
  final SessionCase _sessions;
  final MutatingUnitOfWorkPort _unitOfWork;
  final String _termsVersion;

  Future<OAuthAuthorizePage?> begin({
    required String clientId,
    required String redirectUri,
    required String state,
    required String codeChallenge,
    required Uri resource,
    required List<String>? scopes,
    required String? sessionToken,
  }) async {
    final registered = await _resources.resolve(resource);
    if (registered == null) return null;
    final requested = scopes ?? registered.scopes;
    if (!requested.every(registered.scopes.contains)) return null;

    final redirects =
        await _repository.readRegisteredRedirectUris(clientId) ??
        (await _cimd.resolve(clientId))?.redirectUris;
    if (redirects == null || !redirects.matches(redirectUri)) return null;

    final now = DateTime.timestamp();
    final request = (
      id: const Uuid().v4(),
      clientId: clientId,
      redirectUri: redirectUri,
      state: state,
      codeChallenge: codeChallenge,
      resource: registered.uri,
      scopes: requested,
      expiresAt: now.add(const Duration(minutes: 10)),
    );
    await _repository.createAuthorization(request, createdAt: now);
    return _page(request, sessionToken);
  }

  Future<OAuthAuthorizePage?> resume(String tx, String? sessionToken) async {
    final transaction = await _repository.readAuthorization(tx);
    final request = transaction?.request;
    if (request == null || !request.expiresAt.isAfter(DateTime.timestamp())) {
      return null;
    }
    return _page(request, sessionToken);
  }

  Future<OAuthAuthorizePage?> _page(
    OAuthAuthorizeRequest request,
    String? sessionToken,
  ) async {
    final tx = request.id;
    final session = await _sessions.resolveSession(sessionToken);
    if (session == null) return (tx: tx, consent: null);

    final client = await _repository.readClientPresentation(request.clientId);
    if (client == null) return null;
    final csrf = _newToken();
    final bound = await _repository.bindAuthorization(
      tx,
      (sessionId: session.id, userId: session.accountId, csrfHash: _hash(csrf)),
    );
    if (!bound) return null;
    return (
      tx: tx,
      consent: (
        csrf: csrf,
        clientName: client.name ?? request.clientId,
        verified: client.verified,
        scopes: request.scopes,
      ),
    );
  }

  Future<({String redirectUri, String state, String? code})?> decide({
    required String tx,
    required String sessionToken,
    required String csrf,
    required OAuthApproval? approval,
  }) => _unitOfWork.run(
    action: () async {
      final transaction = await _repository.readAuthorization(tx);
      final binding = transaction?.binding;
      if (transaction == null || binding == null) return null;
      final request = transaction.request;
      if (approval != null && !approval.scopes.every(request.scopes.contains)) {
        return null;
      }

      final consumed = await _repository.consumeAuthorization(
        id: tx,
        sessionTokenHash: SessionCase.hashToken(sessionToken),
        csrfHash: _hash(csrf),
      );
      if (!consumed) return null;

      String? code;
      if (approval != null) {
        code = _newToken();
        final grantId = const Uuid().v4();
        await _repository.createGrant((
          id: grantId,
          userId: binding.userId,
          clientId: request.clientId,
          resource: request.resource,
          scopes: approval.scopes,
          label: request.clientId,
          termsVersion: _termsVersion,
          policy: approval.policy,
        ));
        await _repository.createCode((
          hash: _hash(code),
          grantId: grantId,
          clientId: request.clientId,
          redirectUri: request.redirectUri,
          codeChallenge: request.codeChallenge,
          resource: request.resource,
          scopes: approval.scopes,
          expiresAt: DateTime.timestamp().add(const Duration(minutes: 1)),
          usedAt: null,
        ));
      }
      return (
        redirectUri: request.redirectUri,
        state: request.state,
        code: code,
      );
    },
  );

  Future<bool> switchAccount({
    required String tx,
    required String sessionToken,
    required String csrf,
  }) => _repository.switchAuthorizationAccount(
    id: tx,
    sessionTokenHash: SessionCase.hashToken(sessionToken),
    csrfHash: _hash(csrf),
  );
}

String _newToken() {
  final random = Random.secure();
  return base64UrlEncode(
    List<int>.generate(32, (_) => random.nextInt(256)),
  ).replaceAll('=', '');
}

String _hash(String token) => sha256.convert(utf8.encode(token)).toString();
