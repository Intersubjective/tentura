@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'mcp_forward_controls_fixture.dart';

Future<void> main() => registerGrantTests('share_preapproval', (fixture) {
  late ForwardShare share;
  late String user;
  late JsonObject args;
  setUp(() async {
    share = await ForwardShare.create(fixture());
    user = await share.recipient();
    await share.forward(user, preapprove: true);
    expect((await share.edge(user))['preapproved_at'], isA<DateTime>());
    args = {'request_id': share.id, 'recipient_id': user};
  });

  test(
    'revocation keeps the forward live but a later offer needs admission',
    () async {
      final actor = await controlGrant(fixture());
      final before = await share.edge(user);
      expectApplied(
        await actor.call(revokeApproval, 'withdraw-approval', args),
      );
      final after = await share.edge(user);
      expect(after['id'], before['id']);
      expect(after['cancelled_at'], isNull);
      expect(after['preapproval_revoked_at'], isA<DateTime>());
      await share.offer(user);
      await share.expectOffer(user, admitted: false);
      expect((await share.edge(user))['preapproval_consumed_at'], isNull);
    },
  );

  for (final admitted in [true, false]) {
    test(
      admitted
          ? 'revoking after admission cannot undo membership'
          : 'a recipient cannot withdraw the author’s approval',
      () async {
        final actor = await controlGrant(
          fixture(),
          user: admitted ? grantOwner : user,
        );
        if (admitted) {
          await share.offer(user);
          await share.expectOffer(user, admitted: true, admissionActor: user);
        }
        final before = await controlState(fixture());
        refused(
          await actor.call(revokeApproval, 'not-revocable', args),
          code: 'request_unavailable',
        );
        expect(await controlState(fixture()), before);
        if (!admitted) await share.offer(user);
        await share.expectOffer(user, admitted: true, admissionActor: user);
      },
    );
  }
});
