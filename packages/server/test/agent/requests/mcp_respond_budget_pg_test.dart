@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

Future<void> main() => RequestPgFixture.register('respond_budget', (fixture) {
  test('each applied Request response spends one daily budget unit', () async {
    final data = fixture();
    final offeredRequest = await data.seedResponseRequest();
    final declinedRequest = await data.seedResponseRequest();
    final day = data.privacy.now.toUtc().toIso8601String().substring(0, 10);

    final budgetKey = {'grant': data.grant.id, 'day': day};
    // Start at zero for this grant and UTC day, regardless of fixture setup.
    await data.mcp.oauth.query(
      '''
DELETE FROM public.agent_budget_usage
WHERE grant_id = @grant::uuid AND utc_day = @day::date
''',
      budgetKey,
    );

    Future<int> usage() async {
      final rows = await data.mcp.oauth.query(
        '''
SELECT units FROM public.agent_budget_usage
WHERE grant_id = @grant::uuid AND utc_day = @day::date
''',
        budgetKey,
      );
      return rows.isEmpty ? 0 : rows.single.single! as int;
    }

    expect(await usage(), 0);
    expectApplied(
      await data.call(offerHelpTool, 'offer-van', {
        'request_id': offeredRequest,
        'message': 'I can bring a van.',
      }),
    );
    expect(await usage(), 1, reason: 'Posting the offer costs one unit');

    final withdrawal = {'request_id': offeredRequest, 'reason': 'timing'};
    final withdrawPending = expectConfirmationRequired(
      await data.call(withdrawOfferTool, 'withdraw-van', withdrawal),
    );
    expect(await usage(), 1, reason: 'Awaiting confirmation is free');
    expectApplied(
      await data.call(
        withdrawOfferTool,
        withdrawPending,
        withdrawal,
        confirm: true,
      ),
    );
    expect(await usage(), 2, reason: 'Withdrawing the offer costs one unit');

    final decline = {'request_id': declinedRequest};
    final declinePending = expectConfirmationRequired(
      await data.call(cantHelpTool, 'decline-other-request', decline),
    );
    expect(await usage(), 2, reason: 'Awaiting confirmation is free');
    expectApplied(
      await data.call(cantHelpTool, declinePending, decline, confirm: true),
    );
    expect(await usage(), 3, reason: 'Declining the Request costs one unit');
  });
});
