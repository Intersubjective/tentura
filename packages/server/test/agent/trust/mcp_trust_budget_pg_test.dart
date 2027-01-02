@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart' show expectApplied;
import 'mcp_trust_pg_fixture.dart';

Future<void> main() => TrustPgFixture.register('trust_budget', (fixture) {
  test('trust actions cost one daily unit only when applied', () async {
    final data = fixture();
    final target = await data.people.createPerson();
    final unseen = await data.people.createPerson();
    await data.people.makeVisible([target]);
    final args = {'person_id': target};

    expect(await data.usage(), 0);
    expectApplied(await data.call(connectTool, 'connect', args));
    expect(await data.usage(), 1, reason: 'Connect costs one unit');

    final disconnect = {...args, 'confirm_trust_loss': true};
    expectConfirmationRequired(
      await data.call(disconnectTool, 'disconnect', disconnect),
    );
    expect(await data.usage(), 1, reason: 'Pending disconnect costs nothing');
    expectApplied(
      await data.call(disconnectTool, 'disconnect', disconnect, confirm: true),
    );
    expect(
      await data.usage(),
      2,
      reason: 'Confirmed disconnect costs one unit',
    );

    await data.people.makeVisible([target]);
    expectConfirmationRequired(await data.call(blockTool, 'block', args));
    expect(await data.usage(), 2, reason: 'Pending block costs nothing');
    expectApplied(await data.call(blockTool, 'block', args, confirm: true));
    expect(await data.usage(), 3, reason: 'Confirmed block costs one unit');

    expectApplied(await data.call(unblockTool, 'unblock', args));
    expect(await data.usage(), 4, reason: 'Unblock costs one unit');

    expectTrustRefused(
      await data.call(connectTool, 'connect-unseen', {
        'person_id': unseen,
      }),
    );
    expect(await data.usage(), 4, reason: 'Refused connect costs nothing');
  });
});
