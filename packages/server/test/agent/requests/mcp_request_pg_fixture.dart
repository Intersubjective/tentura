import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';

const requestScopes = ['requests.write'];

final class RequestPgFixture {
  RequestPgFixture(this.privacy, this.grant, this.owner)
    // The confirmation fixture's own probe substitutes synthetic tools.
    : mcp = McpPgFixture(privacy.oauth, requestContext: const {});

  final ConfirmationPgFixture privacy;
  final ConfirmationGrant grant;
  final String owner;
  final McpPgFixture mcp;

  static Future<void> register(
    String name,
    void Function(RequestPgFixture Function()) tests, {
    bool grouped = false,
  }) => ConfirmationPgFixture.register(
    name,
    (fixture) {
      late RequestPgFixture requests;
      setUp(() async {
        final harness = fixture();
        final grant = await harness.issue(scopes: requestScopes);
        final owner = await grantOwner(harness, grant);
        requests = RequestPgFixture(harness, grant, owner);
      });
      tests(() => requests);
    },
    contactMatchHmacKeys: '1:request-privacy-test-key',
    grouped: grouped,
  );

  Future<http.Response> call(
    String tool,
    String operation,
    JsonObject arguments, {
    ConfirmationGrant? asGrant,
    bool? confirm,
  }) => privacy.call(
    asGrant ?? grant,
    via: mcp.probe,
    tool: tool,
    id: operation,
    arguments: arguments,
    confirm: confirm,
  );

  // Seed the starting state independently of the MCP writes under test.
  Future<String> seed({
    required bool published,
    String title = 'Move the community desk',
    String description = 'Carry a desk to the library.',
    bool foreign = false,
  }) async {
    final author = foreign
        ? await PeopleReadPgFixture(mcp).createUser('Another organizer')
        : owner;
    final id = generateId('B');
    await mcp.oauth.query(
      '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at)
VALUES (@id, @author, @title, @description, 0, @status,
        CASE WHEN @published THEN now() END)
''',
      {
        'id': id,
        'author': author,
        'title': title,
        'description': description,
        'status':
            (published ? BeaconStatus.open : BeaconStatus.draft).smallintValue,
        'published': published,
      },
    );
    return id;
  }

  Future<JsonObject> row(String id) async {
    final rows = await mcp.oauth.query(
      '''
SELECT id, user_id, kind, title, description,
       status, published_at, start_at, end_at, deadline_date::text AS deadline_date,
       to_jsonb(b) ? 'needs' AS has_needs,
       to_jsonb(b) ? 'primary_need_slug' AS has_primary_need_slug
FROM public.beacon b WHERE id = @id
''',
      {'id': id},
    );
    return rows.single.toColumnMap();
  }
}

JsonObject expectApplied(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isNot(true), reason: response.body);
  return result;
}
