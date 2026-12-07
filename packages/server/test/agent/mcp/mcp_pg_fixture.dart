import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

/// Declares a test method through server-side Shelf context. HTTP clients
/// cannot supply this context.
final class McpTestMethod {
  McpTestMethod(this.name, {this.requiredScopes = const []});

  final String name;
  final List<String> requiredScopes;
  int invocations = 0;

  Map<String, Object> get requestContext => {
    'tentura.test.mcpMethods':
        <
          String,
          ({
            List<String> requiredScopes,
            Map<String, Object?> Function() invoke,
          })
        >{
          name: (
            requiredScopes: requiredScopes,
            invoke: () {
              invocations++;
              return {'performed': true};
            },
          ),
        },
  };
}

final class McpPgFixture {
  McpPgFixture(this.oauth, {required Map<String, Object> requestContext}) {
    final client = MockClient((request) async {
      final response = await oauth.api(
        Request(
          request.method,
          request.url,
          headers: request.headers,
          body: request.bodyBytes,
          context: requestContext,
        ),
      );
      return http.Response.bytes(
        await response.read().expand((chunk) => chunk).toList(),
        response.statusCode,
        headers: response.headers,
      );
    });
    addTearDown(client.close);
    probe = McpProbe(client, Uri.parse(oauth.origin));
  }

  final OAuthAuthorizeFixture oauth;
  late final McpProbe probe;

  static Future<void> register(
    String name,
    void Function(McpPgFixture Function()) tests, {
    Map<String, Object> requestContext = const {},
  }) async {
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_MCP_${name.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_mcp_$name',
    );
    final skip = await pgSkipReason(target);
    if (skip != null) {
      test('Postgres unavailable', () {}, skip: skip);
      return;
    }
    late McpPgFixture fixture;
    setUpAll(() async {
      fixture = McpPgFixture(
        await startTokenFixture(target),
        requestContext: requestContext,
      );
    });
    setUp(() => fixture.oauth.reset());
    tests(() => fixture);
  }

  Future<IssuedTokens> issue({
    String? audience,
    List<String> scopes = tokenScopes,
  }) async {
    final code = await oauth.approveCode(audience: audience, scopes: scopes);
    return expectIssuedTokens(
      await oauth.redeem(
        code,
        overrides: {'resource': ?audience},
      ),
    );
  }
}
