import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

/// Use the same owner for human forwards through GraphQL and MCP writes.
Future<RequestPgFixture> shareWriter(
  McpPgFixture api, {
  bool admissionScope = false,
  AgentAdmissionMode mode = AgentAdmissionMode.any,
}) async {
  final tokens = await api.issueGrant(
    scopes: [...requestScopes, if (admissionScope) 'admission.write'],
  );
  final grant = (id: await api.grantId(tokens), token: tokens.access);
  final privacy = ConfirmationPgFixture(api.oauth);
  await privacy.setMode(grant, AgentConfirmMode.negativeOnly);
  final rows = await api.oauth.query(
    '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{admission_mode}', to_jsonb(@mode::text))
WHERE id = @grant::uuid
RETURNING user_id
''',
    {'grant': grant.id, 'mode': mode.value},
  );
  expect(rows.single.single, grantOwner);
  return RequestPgFixture(privacy, grant, grantOwner);
}
