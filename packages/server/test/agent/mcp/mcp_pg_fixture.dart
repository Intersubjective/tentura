import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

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
  McpPgFixture(this.oauth, {required Map<String, Object> requestContext})
    : probe = createMcpProbe(
        oauth.api,
        Uri.parse(oauth.origin),
        requestContext: requestContext,
      );

  final OAuthAuthorizeFixture oauth;
  final McpProbe probe;

  static Future<void> register(
    String name,
    void Function(McpPgFixture Function()) tests, {
    Map<String, Object> requestContext = const {},
    int connections = 1,
    String? lastInclusiveVersion,
    // Runs inside setUpAll before the server's dependency graph is built, so
    // a suite can pre-register a test double (e.g. a counting TenturaDb).
    Future<void> Function()? beforeStart,
    // Lets a suite resolve people by email (contact checks hash with it).
    String? contactMatchHmacKeys,
  }) async {
    // Keep readable group descriptions separate from PostgreSQL identifiers.
    final databaseKey = name.replaceAll(' ', '_');
    final target = DisposablePgTarget.fromNamedEnvironment(
      envVarName: 'TENTURA_MCP_${databaseKey.toUpperCase()}_TEST_DB',
      defaultNamePrefix: 'tentura_test_mcp_$databaseKey',
    );
    final skip = await pgSkipReason(target);
    if (skip != null) {
      test('Postgres unavailable', () {}, skip: skip);
      return;
    }
    // A parity entrypoint can register several suites in one isolate. Release
    // each disposable database and its GetIt graph before starting the next.
    group('MCP $name', () {
      late McpPgFixture fixture;
      setUpAll(() async {
        await beforeStart?.call();
        fixture = McpPgFixture(
          await startTokenFixture(
            target,
            maxConnectionCount: connections,
            lastInclusiveVersion: lastInclusiveVersion,
            contactMatchHmacKeys: contactMatchHmacKeys,
          ),
          requestContext: requestContext,
        );
      });
      setUp(() => fixture.oauth.reset());
      tests(() => fixture);
    });
  }

  /// Keep the retired taxonomy at m0436 for non-disclosure assertions, but
  /// install the independent statement schema used by today's search readers.
  Future<void> installStatementSearchOnLegacyTaxonomy() async {
    for (final migration in [m0443, m0444, m0445, m0455, m0456, m0457]) {
      for (final sql in migration.statements) {
        await oauth.writer.execute(sql);
      }
    }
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

/// Asserts the shared insufficient-scope denial: HTTP 403 with a Bearer
/// challenge that names the missing [scope], and no JSON-RPC result.
void expectMcpScopeDenial(http.Response response, String scope) {
  expect(response.statusCode, 403, reason: response.body);
  final challenge = response.headers['www-authenticate'];
  expect(challenge, isNotNull, reason: 'A denial must carry a challenge');
  expect(challenge, startsWith('Bearer '));
  expect(challenge, contains('error="insufficient_scope"'));
  expect(challenge, contains(scope));
  expect(response.body, isNot(contains('"result"')));
}

/// Asserts the shared unauthenticated denial for a revoked or unknown token.
void expectMcpUnauthenticated(http.Response response) {
  expect(response.statusCode, 401, reason: response.body);
  expect(response.headers['www-authenticate'], startsWith('Bearer '));
  expect(response.body, isNot(contains('"result"')));
}
