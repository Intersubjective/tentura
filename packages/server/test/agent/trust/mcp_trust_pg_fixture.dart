import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';

const connectTool = 'tentura_connect';
const disconnectTool = 'tentura_disconnect';
const blockTool = 'tentura_block';
const unblockTool = 'tentura_unblock';
const trustTools = [connectTool, disconnectTool, blockTool, unblockTool];

final class TrustPeoplePgFixture {
  TrustPeoplePgFixture(this.mcp, this.owner);

  final McpPgFixture mcp;
  final String owner;

  Future<String> createPerson() =>
      PeopleReadPgFixture(mcp).createUser('Garden neighbour');

  Future<void> makeVisible(List<String> people) => mcp.oauth.query(
    '''
INSERT INTO public.person_visible_set_cache
  (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @owner, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @people::text[]
)
ON CONFLICT (viewer_id, ctx) DO UPDATE SET
  mr_epoch = EXCLUDED.mr_epoch,
  trust_gen = EXCLUDED.trust_gen,
  peer_ids = EXCLUDED.peer_ids
''',
    {'owner': owner, 'people': TypedValue(Type.textArray, people)},
  );

  Future<void> seedBlock(String person) => getIt<UserBlockCase>().block(
    blockerId: owner,
    blockedId: person,
    cascadeMode: 0,
  );

  // Give invalid or unauthorized calls targets on which a well-formed,
  // authorized call could actually act.
  Future<void> prepareTargets(String tool, List<String> people) async {
    switch (tool) {
      case disconnectTool:
        for (final person in people) {
          await PeopleReadPgFixture(mcp).voteFor(owner, person);
        }
      case unblockTool:
        for (final person in people) {
          await seedBlock(person);
        }
    }
    if (tool != unblockTool) await makeVisible(people);
  }

  Future<int?> vote(String person) async {
    final rows = await mcp.oauth.query(
      'SELECT amount FROM public.vote_user '
      'WHERE subject = @owner AND object = @person',
      {'owner': owner, 'person': person},
    );
    return rows.singleOrNull?.single as int?;
  }

  Future<bool> isBlocked(String person) async {
    final rows = await mcp.oauth.query(
      'SELECT 1 FROM public.user_block '
      'WHERE blocker_id = @owner AND blocked_id = @person',
      {'owner': owner, 'person': person},
    );
    return rows.isNotEmpty;
  }

  Future<JsonObject> snapshot() async => {
    'votes': await mcp.oauth
        .query(
          'SELECT * FROM public.vote_user WHERE subject = @owner ORDER BY object',
          {'owner': owner},
        )
        .then((rows) => rows.map((row) => row.toColumnMap()).toList()),
    'blocks': await mcp.oauth
        .query(
          'SELECT * FROM public.user_block WHERE blocker_id = @owner '
          'ORDER BY blocked_id, origin_id',
          {'owner': owner},
        )
        .then((rows) => rows.map((row) => row.toColumnMap()).toList()),
  };
}

final class TrustPgFixture {
  TrustPgFixture(this.confirmations, this.grant, this.people);

  final ConfirmationPgFixture confirmations;
  final ConfirmationGrant grant;
  final TrustPeoplePgFixture people;

  static Future<void> register(
    String name,
    void Function(TrustPgFixture Function()) tests,
  ) => ConfirmationPgFixture.register(name, (fixture) {
    late TrustPgFixture trust;
    setUp(() async {
      final confirmations = fixture();
      final grant = await confirmations.issue(
        scopes: ['tentura.read', 'trust.write'],
      );
      final owner = await grantOwner(confirmations, grant);
      // Do not install the confirmation fixture's synthetic tools.
      final mcp = McpPgFixture(confirmations.oauth, requestContext: const {});
      trust = TrustPgFixture(
        confirmations,
        grant,
        TrustPeoplePgFixture(mcp, owner),
      );
    });
    tests(() => trust);
  });

  Future<http.Response> call(
    String tool,
    String operation,
    JsonObject arguments, {
    bool? confirm,
  }) => confirmations.call(
    grant,
    via: people.mcp.probe,
    tool: tool,
    id: operation,
    arguments: arguments,
    confirm: confirm,
  );

  Future<JsonObject?> budgetRow() async {
    final day = confirmations.now.toUtc().toIso8601String().substring(0, 10);
    final rows = await people.mcp.oauth.query(
      'SELECT * FROM public.agent_budget_usage '
      'WHERE grant_id = @grant::uuid AND utc_day = @day::date',
      {'grant': grant.id, 'day': day},
    );
    return rows.singleOrNull?.toColumnMap();
  }

  Future<int> usage() async => ((await budgetRow())?['units'] as int?) ?? 0;
}

void expectTrustRefused(http.Response response) {
  final result = confirmationResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  expect(
    toolErrorDetails(result),
    isNot(containsPair('code', 'confirmation_required')),
    reason: response.body,
  );
}
