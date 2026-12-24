@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/agent_operation_repository.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/forward_delivery_result.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';

import '../support/forward_preapproval_pg_fixture.dart';
import 'grants/agent_grants_pg_fixture.dart';

/// Exercise the write boundary with a real operation claim, without depending
/// on the later MCP share tool. As in the bud tests, bind new optional inputs
/// at call time so the old server can still compile and run the test.
Future<ForwardDeliveryResult> _preapprove(
  ForwardShare share,
  String recipient,
  AgentOperationKey key,
) {
  final forward = getIt<ForwardCase>().forward;
  try {
    return Function.apply(forward, const [], {
          #senderId: grantOwner,
          #beaconId: share.id,
          #recipientIds: [recipient],
          #preapprove: true,
          #agentOperation: key,
        })
        as Future<ForwardDeliveryResult>;
    // ignore: avoid_catching_errors
  } on NoSuchMethodError catch (error) {
    fail('Forwarding does not yet accept an agent pre-approval: $error');
  }
}

Future<void> main() => registerGrantTests('approval_grant', (fixture) {
  test('turning admission off and revoking a grant blocks new approvals '
      'but honors an earlier decision when the recipient offers', () async {
    final api = fixture();
    final share = await ForwardShare.create(api);
    const scopes = ['requests.write', 'admission.write'];
    final grant = await api.seedGrant(scopes: scopes);
    final operations = AgentOperationRepository(getIt<TenturaDb>());
    final first = await share.recipient();
    final second = await share.recipient();

    Future<void> approve(String recipient, String operationId) async {
      final key = AgentOperationKey(
        grantId: grant,
        tool: 'tentura_request_share',
        operationId: operationId,
      );
      final claim = await operations.claim(key, {
        'request_id': share.id,
        'recipients': [recipient],
        'preapprove': true,
      });
      expect(claim, isA<AgentOperationAcquired>());
      final result = await _preapprove(share, recipient, key);
      expect(result.deliveredRecipientIds, [recipient]);
      await operations.complete(
        key,
        (claim as AgentOperationAcquired).fence,
        AgentOperationResult({'request_id': share.id}),
      );
    }

    Future<void> expectRefusal(String operationId) async {
      await expectLater(
        approve(second, operationId),
        throwsA(isA<UnauthorizedException>()),
      );
      final rows = await api.oauth.query(
        '''
SELECT id FROM public.beacon_forward_edge
WHERE beacon_id = @id AND recipient_id = @recipient AND preapproved_at IS NOT NULL
''',
        {'id': share.id, 'recipient': second},
      );
      expect(rows, isEmpty);
    }

    await approve(first, 'initial-share');
    final before = await share.edge(first);
    expect(before['preapproved_at'], isA<DateTime>());
    expect(before['preapproved_by_operation'], 'initial-share');
    expect(before['preapproval_consumed_at'], isNull);
    expect(before['preapproval_revoked_at'], isNull);

    await api.expectMutationSuccess(
      share.authorJwt,
      updateGrant(
        grant,
        scopes,
        version: await api.grantVersion(share.authorJwt, grant),
        admissionMode: AgentAdmissionMode.off,
      ),
      'agentGrantUpdate',
    );
    await expectRefusal('admission-off');
    await api.expectMutationSuccess(
      share.authorJwt,
      revokeGrant(grant),
      'agentGrantRevoke',
    );
    await share.offer(first);
    await share.expectOffer(first, admitted: true, admissionActor: first);
    final after = await share.edge(first);
    expect(after['id'], before['id']);
    expect(after['preapproved_by_operation'], 'initial-share');
    expect(after['preapproval_consumed_at'], isA<DateTime>());
    expect(after['preapproval_revoked_at'], isNull);
    await expectRefusal('grant-revoked');
  });
});
