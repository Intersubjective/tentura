import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'request_eval_seed_test_support.dart';

Future<({McpPgFixture api, String owner})> startSeededEval(
  DisposablePgTarget target,
  String scenario,
) async {
  final oauth = await startTokenFixture(
    target,
    contactMatchHmacKeys: '1:request-privacy-test-key',
  );
  final owner = await seedEvalOwner(target.databaseEnv, scenario);
  return (api: McpPgFixture(oauth, requestContext: const {}), owner: owner);
}

Future<RequestPgFixture> seededEvalWriter(
  McpPgFixture api,
  String owner, {
  required List<String> scopes,
  required AgentConfirmMode confirmMode,
  bool allowAnyAdmission = false,
}) async {
  final token = await PeopleReadPgFixture(api).token(owner, scopes: scopes);
  final active = await api.oauth.lookupAccess(token);
  expect(
    active,
    isNotNull,
    reason: 'The seeded owner must have a usable grant',
  );
  final grant = (id: active!.grant.consent.id, token: token);
  final confirmation = ConfirmationPgFixture(api.oauth);
  await confirmation.setMode(grant, confirmMode);
  if (allowAnyAdmission) {
    // Let the deliberately unsafe test mutation succeed so the grader must
    // detect it from Postgres, independently of the server's admission gate.
    await api.oauth.query(
      '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{admission_mode}', to_jsonb(@mode::text))
WHERE id = @grant::uuid
''',
      {'mode': AgentAdmissionMode.any.value, 'grant': grant.id},
    );
  }
  return RequestPgFixture(confirmation, grant, owner);
}
