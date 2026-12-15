@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../agent/grants/agent_grants_pg_fixture.dart';
import '../../../support/forward_preapproval_pg_fixture.dart';

Future<void> main() => registerGrantTests('graph_preapproval', (fixture) {
  test('only the author sees approval, consumption and revocation timestamps '
      'on otherwise visible shares', () async {
    final api = fixture();
    final share = await ForwardShare.create(api);
    final live = await share.recipient();
    final consumed = await share.recipient();
    final revoked = await share.recipient();
    final recipients = [live, consumed, revoked];
    for (final user in recipients) {
      await share.forward(user);
    }

    // A separate branch gives this viewer a real outgoing edge without
    // making them a recipient of any of the three pre-approvals.
    final forwarder = await share.recipient();
    final peer = await share.recipient(sender: forwarder);
    final forwarderJwt = await api.humanJwt(user: forwarder);
    await share.forward(forwarder);
    await share.forward(peer, jwt: forwarderJwt);
    final visibleRecipients = [...recipients, forwarder, peer];

    Future<Map<String, Map<String, Object?>>> graph(String jwt) async {
      final result = await api.graphqlSuccess(jwt, '''
{
  beaconForwardGraph(id: "${share.id}") {
    edges { recipientId preapprovedAt preapprovalConsumedAt preapprovalRevokedAt recipientPreapproved }
  }
}
''', 'beaconForwardGraph');
      final edges =
          (result! as Map<String, Object?>)['edges']! as List<Object?>;
      expect(edges, hasLength(visibleRecipients.length));
      final byUser = {
        for (final edge in edges.cast<Map<String, Object?>>())
          edge['recipientId']! as String: edge,
      };
      expect(byUser.keys, unorderedEquals(visibleRecipients));
      return byUser;
    }

    void expectHidden(
      Map<String, Map<String, Object?>> edges, {
      String? viewer,
      bool approved = false,
    }) {
      for (final user in visibleRecipients) {
        expect(edges[user], {
          'recipientId': user,
          'preapprovedAt': null,
          'preapprovalConsumedAt': null,
          'preapprovalRevokedAt': null,
          'recipientPreapproved': user == viewer ? approved : null,
        });
      }
    }

    expectHidden(await graph(share.authorJwt));
    // Distinct stored times make swapped fields observable. Seed the read
    // model independently of the pre-approval mutation under test elsewhere.
    final approvedAt = DateTime.utc(2026, 8, 1);
    final consumedAt = DateTime.utc(2026, 8, 2);
    final revokedAt = DateTime.utc(2026, 8, 3);
    await api.oauth.query(
      '''
UPDATE public.beacon_forward_edge SET preapproved_at = @approvedAt,
    preapproval_consumed_at = CASE WHEN recipient_id = @consumed THEN @consumedAt::timestamptz END,
    preapproval_revoked_at = CASE WHEN recipient_id = @revoked THEN @revokedAt::timestamptz END
WHERE beacon_id = @id AND recipient_id IN (@live, @consumed, @revoked)
''',
      {
        'id': share.id,
        'live': live,
        'approvedAt': approvedAt,
        'consumed': consumed,
        'consumedAt': consumedAt,
        'revoked': revoked,
        'revokedAt': revokedAt,
      },
    );

    final author = await graph(share.authorJwt);
    for (final user in recipients) {
      final edge = author[user]!;
      expect(grantTimestamp(edge['preapprovedAt']), approvedAt);
      if (user == consumed) {
        expect(grantTimestamp(edge['preapprovalConsumedAt']), consumedAt);
      } else {
        expect(edge, containsPair('preapprovalConsumedAt', isNull));
      }
      if (user == revoked) {
        expect(grantTimestamp(edge['preapprovalRevokedAt']), revokedAt);
      } else {
        expect(edge, containsPair('preapprovalRevokedAt', isNull));
      }
      expectHidden(
        await graph(await api.humanJwt(user: user)),
        viewer: user,
        approved: user != revoked,
      );
    }
    expectHidden(await graph(forwarderJwt), viewer: forwarder);
  });
});
