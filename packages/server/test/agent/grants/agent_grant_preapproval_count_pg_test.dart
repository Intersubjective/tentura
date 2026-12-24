@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/forward_preapproval_pg_fixture.dart';
import 'agent_grants_pg_fixture.dart';

Future<void> main() => registerGrantTests('grant_approval_count', (fixture) {
  test('grant history counts only its own live approvals on edges and pending '
      'shares, even after grant revocation', () async {
    final api = fixture();
    final share = await ForwardShare.create(api);
    const scopes = ['requests.write', 'admission.write'];
    final grant = await api.seedGrant(scopes: scopes);
    final other = await api.seedGrant(scopes: scopes);

    Future<void> expectCounts(int count, {bool revoked = false}) async {
      final result = await api.graphqlSuccess(
        share.authorJwt,
        '{ myAgentGrants { id revoked preapprovalCount } }',
        'myAgentGrants',
      );
      expect(
        result,
        unorderedEquals([
          {'id': grant, 'revoked': revoked, 'preapprovalCount': count},
          {'id': other, 'revoked': false, 'preapprovalCount': 0},
        ]),
      );
    }

    await expectCounts(0);
    // One completed share operation can cover several recipients. Count
    // decisions, not operations, and do not charge a human decision to either grant.
    const operation = 'share-desk';
    await api.oauth.query(
      '''
INSERT INTO public.agent_operation
  (grant_id, tool, operation_id, args_hash, state, result, fence)
VALUES (@grant::uuid, 'tentura_request_share', @op, repeat('a',64), 'done', '{}', 1)
''',
      {'grant': grant, 'op': operation},
    );
    final user = await share.recipient();
    final consumed = await share.recipient();
    final human = await share.recipient();
    await api.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, preapproved_at,
   preapproved_by_operation, preapproval_consumed_at)
VALUES (@id, @author, @user, now(), @op, NULL),
       (@id, @author, @consumed, now(), @op, now()),
       (@id, @author, @human, now(), NULL, NULL)
''',
      {
        'id': share.id,
        'author': grantOwner,
        'user': user,
        'consumed': consumed,
        'human': human,
        'op': operation,
      },
    );
    await expectCounts(1);
    final person = await share.phantom();
    await api.oauth.writer.executeWithOwnerScopes(
      [grantOwner],
      Sql.named('''
INSERT INTO public.phantom_pending_forward
  (id, beacon_id, sender_id, phantom_id, note, preapproved_at, preapproved_by_operation)
VALUES (@pending, @id, @author, @person, '', now(), @op)
'''),
      parameters: {
        'pending': generateId('PF'),
        'id': share.id,
        'author': grantOwner,
        'person': person,
        'op': operation,
      },
    );
    await expectCounts(2);
    await share.revoke((await share.edge(user))['id']! as String);
    await expectCounts(1);
    await api.expectMutationSuccess(
      share.authorJwt,
      revokeGrant(grant),
      'agentGrantRevoke',
    );
    await expectCounts(1, revoked: true);
  });
});
