@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/forward_preapproval_pg_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import 'mcp_forward_controls_fixture.dart'
    show controlGrant, refused, updateShare;
import 'mcp_request_pg_fixture.dart';
import 'mcp_share_pg_fixture.dart';

Future<void> main() => registerGrantTests('share_cancel', (fixture) {
  test(
    'Cancelling a share requires confirmation and leaves a later offer pending',
    () async {
      final api = fixture();
      final writer = await shareWriter(api);
      final share = await ForwardShare.create(api);
      final user = await share.recipient();
      // Set up through the app so this test does not depend on MCP sharing.
      await share.forward(user, preapprove: true);
      final before = await share.edge(user);
      expect(before['preapproved_at'], isA<DateTime>());
      expect(before['cancelled_at'], isNull);
      expect(before['preapproval_revoked_at'], isNull);

      const tool = 'tentura_share_cancel';
      final args = {'request_id': share.id, 'recipient_id': user};
      final operation = expectConfirmationRequired(
        await writer.call(tool, 'cancel-share', args),
      );
      expect(await share.edge(user), before);

      expectApplied(await writer.call(tool, operation, args, confirm: true));
      final cancelled = await share.edge(user);
      expect(cancelled['id'], before['id']);
      expect(cancelled['cancelled_at'], isA<DateTime>());
      expect(cancelled['preapproval_revoked_at'], isA<DateTime>());

      await share.offer(user);
      await share.expectOffer(user, admitted: false);
      expect((await share.edge(user))['preapproval_consumed_at'], isNull);
    },
  );

  for (final action in ['read', 'decline', 'forward onward', 'offer help']) {
    test(
      'after recipients $action the sender cannot cancel but can correct the note',
      () async {
        final api = fixture();
        final actor = await controlGrant(api);
        final share = await ForwardShare.create(api);
        final user = await share.recipient();
        await share.forward(user);
        final jwt = await api.humanJwt(user: user);
        switch (action) {
          case 'read':
            await api.expectMutationSuccess(
              jwt,
              'mutation { beaconForwardMarkRead(id: "${share.id}") }',
              'beaconForwardMarkRead',
            );
          case 'decline':
            await api.expectMutationSuccess(
              jwt,
              'mutation { beaconCantHelp(id: "${share.id}") }',
              'beaconCantHelp',
            );
          case 'forward onward':
            await share.forward(await share.recipient(sender: user), jwt: jwt);
          case 'offer help':
            await share.offer(user);
        }
        final before = await share.edge(user);
        expect(before['cancelled_at'], isNull);
        final pair = {'request_id': share.id, 'recipient_id': user};
        refused(
          await actor.call('tentura_share_cancel', 'cannot-cancel', pair),
          code: 'request_unavailable',
        );
        expect(await share.edge(user), before);
        expectApplied(
          await actor.call(updateShare, 'correct-note', {
            ...pair,
            'note': 'Meet upstairs',
          }),
        );
        final active = await share.edge(user);
        expect(active['id'], before['id']);
        expect(active['note'], 'Meet upstairs');
        expect(active['cancelled_at'], isNull);
      },
    );
  }
});
