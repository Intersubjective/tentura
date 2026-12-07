import '../entity/agent_auth.dart';
import '../port/agent_auth_repository_port.dart';

/// Validates an OAuth resource identifier against the registered audiences.
final class AgentResourceRegistry {
  const AgentResourceRegistry(this._repository);

  final AgentAuthRepositoryPort _repository;

  Future<OAuthResource?> resolve(Uri resource) async {
    if (!resource.isAbsolute) return null;
    return _repository.readResource(resource.toString());
  }
}
