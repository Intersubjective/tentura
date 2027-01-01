import 'package:injectable/injectable.dart';

import 'package:tentura/domain/exception/server_exception.dart';
import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';

import '../../data/repository/credentials_repository.dart';
import '../entity/agent_grant.dart';
import '../entity/agent_operation.dart';
import '../entity/sign_in_methods.dart';
import '../entity/web_link_provider.dart';
import '../port/agent_grant_repository_port.dart';

@injectable
final class CredentialsCase {
  CredentialsCase(
    this._repository,
    this._authLocalRepository, [
    this._agentGrants,
  ]);

  @factoryMethod
  CredentialsCase.withAgentGrants(
    CredentialsRepository repository,
    AuthLocalRepositoryPort authLocalRepository,
    AgentGrantRepositoryPort agentGrants,
  ) : this(repository, authLocalRepository, agentGrants);

  final CredentialsRepository _repository;
  final AuthLocalRepositoryPort _authLocalRepository;
  final AgentGrantRepositoryPort? _agentGrants;

  Future<SignInMethods> fetch() => _repository.fetchCredentials();

  Future<List<AgentGrant>> fetchAgentGrants() async =>
      await _agentGrants?.fetch() ?? const [];

  Future<void> updateAgentGrant(AgentGrant grant) =>
      _grantRepository.update(grant);

  Future<void> revokeAgentGrant(String id) => _grantRepository.revoke(id);

  Future<AgentOperationPage> fetchAgentOperations(
    String grantId, {
    String? cursor,
  }) => _grantRepository.fetchOperations(grantId, cursor: cursor);

  Future<void> undoAgentOperation(String id, {bool confirmTrustLoss = false}) =>
      _grantRepository.undoOperation(id, confirmTrustLoss: confirmTrustLoss);

  AgentGrantRepositoryPort get _grantRepository =>
      _agentGrants ?? (throw StateError('Assistant access is unavailable'));

  Future<void> remove(String id) => _repository.removeCredential(id);

  /// Generate + link a recovery seed; persists locally when the account has
  /// none yet. Returns the seed for show-once backup.
  Future<String> linkRecoverySeed() async {
    final seed = await _repository.linkSeed();
    final accountId = await _authLocalRepository.getCurrentAccountId();
    if (accountId.isNotEmpty) {
      await _authLocalRepository.storeLinkedSeedIfAbsent(accountId, seed);
    }
    return seed;
  }

  Future<void> linkGoogleNative() => _repository.linkGoogleNative();

  Future<String> linkStartUrl(WebLinkProvider provider) =>
      _repository.fetchLinkStartUrl(provider);

  Future<void> startEmailLink(String email) =>
      _repository.startEmailLink(email);

  /// Credential/other exceptions pass through; only a raw HTTP status is
  /// mapped. Non-Exception errors become [ServerUnknownException].
  Exception mapRemoveError(Object error) => error is ServerStatusException
      ? CredentialsRepository.mapRemoveStatus(error.statusCode)
      : error is Exception
      ? error
      : const ServerUnknownException();

  /// Same shape as [mapRemoveError], with the link status mapper.
  Exception mapLinkError(Object error) => error is ServerStatusException
      ? CredentialsRepository.mapLinkStatus(error.statusCode)
      : error is Exception
      ? error
      : const ServerUnknownException();
}
