import 'package:uuid/uuid.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/agent_redirect_uris.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/util/oauth_secret.dart';

import 'oauth_token_case.dart';

/// QA only: the grant and access token a user's assistant holds after the
/// user approves its connection, without driving the consent pages. The
/// grant, token family and token are the ones the consent and token
/// endpoints write, so MCP authorizes the token exactly as in production.
final class QaAgentGrantFixtureCase {
  const QaAgentGrantFixtureCase(this._repository, this._unitOfWork);

  static final _redirect = AgentRedirectUris.tryParse(const [
    'http://127.0.0.1/qa-integration/callback',
  ])!;

  final AgentAuthRepositoryPort _repository;
  final MutatingUnitOfWorkPort _unitOfWork;

  /// Returns the access token of a new grant of [scopes] on [resource].
  Future<String?> issue({
    required String userId,
    required Uri resource,
    required List<String> scopes,
    required AgentGrantPolicy policy,
    required String termsVersion,
  }) async {
    final clientId = await _repository.registerDynamicClient(
      redirectUris: _redirect,
      clientName: 'QA integration assistant',
    );
    if (clientId == null) return null;
    final access = newOAuthSecret();
    await _unitOfWork.run(
      action: () async {
        final grantId = const Uuid().v4();
        await _repository.createGrant((
          id: grantId,
          userId: userId,
          clientId: clientId,
          resource: resource.toString(),
          scopes: scopes,
          label: clientId,
          termsVersion: termsVersion,
          policy: policy,
        ));
        final familyId = const Uuid().v4();
        await _repository.createFamily((
          id: familyId,
          grantId: grantId,
          resource: resource.toString(),
          scopes: scopes,
        ));
        await _repository.createToken((
          hash: hashOAuthSecret(access),
          familyId: familyId,
          kind: AgentTokenKind.access,
          expiresAt: DateTime.timestamp().add(OAuthTokenCase.accessLifetime),
          rotatedTo: null,
          graceUntil: null,
          spentAt: null,
        ));
      },
      actorUserId: userId,
    );
    return access;
  }
}
