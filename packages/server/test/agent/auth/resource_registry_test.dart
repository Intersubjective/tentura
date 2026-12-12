import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_resource_registry.dart';

void main() {
  test('OAuth resource validation follows registry membership', () async {
    final issuer = Uri.parse('https://tentura.test');
    final mcp = issuer.resolve('/mcp');
    final other = issuer.resolve('/other');
    final repository = _ResourceRepository()..register(mcp, ['tentura.read']);
    final registry = AgentResourceRegistry(repository);

    final registered = await registry.resolve(mcp);
    expect(registered?.uri, mcp.toString());
    expect(registered?.scopes, ['tentura.read']);
    expect(await registry.resolve(other), isNull);

    repository.register(other, ['calendar.read']);

    final added = await registry.resolve(other);
    expect(added?.uri, other.toString());
    expect(added?.scopes, ['calendar.read']);
  });
}

final class _ResourceRepository extends Fake
    implements AgentAuthRepositoryPort {
  final _resources = <String, OAuthResource>{};

  void register(Uri uri, List<String> scopes) {
    final key = uri.toString();
    _resources[key] = (uri: key, scopes: scopes);
  }

  @override
  Future<OAuthResource?> readResource(String uri) async => _resources[uri];
}
