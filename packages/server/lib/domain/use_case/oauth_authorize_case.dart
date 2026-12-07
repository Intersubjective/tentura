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

  Future<({String tx, String? csrf})?> begin({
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

    final session = await _sessions.resolveSession(sessionToken);
    final csrf = session == null ? null : _newToken();
    final now = DateTime.timestamp();
    final tx = const Uuid().v4();
    await _repository.createAuthorization(
      (
        id: tx,
        clientId: clientId,
        redirectUri: redirectUri,
        state: state,
        codeChallenge: codeChallenge,
        resource: registered.uri,
        scopes: requested,
        expiresAt: now.add(const Duration(minutes: 10)),
      ),
      createdAt: now,
      binding: session == null || csrf == null
          ? null
          : (
              sessionId: session.id,
              userId: session.accountId,
              csrfHash: _hash(csrf),
            ),
    );
    return (tx: tx, csrf: csrf);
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
}

String _newToken() {
  final random = Random.secure();
  return base64UrlEncode(
    List<int>.generate(32, (_) => random.nextInt(256)),
  ).replaceAll('=', '');
}

String _hash(String token) => sha256.convert(utf8.encode(token)).toString();
