@Tags(['pg', 'multi-connection'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_transport_fixture.dart' show expectMcpError;
import 'mcp_forward_controls_fixture.dart';

Future<void> main() => registerGrantTests(
  'edit_forward',
  (fixture) {
    late ForwardShare share;
    late RequestPgFixture actor;
    late String user;
    late JsonObject args;
    setUp(() async {
      final api = fixture();
      actor = await controlGrant(api);
      share = await ForwardShare.create(api);
      user = await share.recipient();
      final delivered = await api.graphqlSuccess(share.authorJwt, '''
    mutation {
      beaconForward(id: "${share.id}", recipientIds: ["$user"],
        note: "Original", reasons: ["transport"]) { deliveredRecipientIds }
    }''', 'beaconForward');
      expect(delivered, containsPair('deliveredRecipientIds', [user]));
      args = {
        'request_id': share.id,
        'recipient_id': user,
        'note': 'Bring a trolley',
      };
    });

    Future<void> check(
      Object? edgeId,
      String note,
      List<String> reasons,
    ) async {
      final edge = await share.edge(user);
      expect(edge['id'], edgeId);
      expect(edge['note'], note);
      expect(edge['cancelled_at'], isNull);
      final app = await fixture().graphqlSuccess(
        share.authorJwt,
        '{ beaconInvolvement(id: "${share.id}") { myForwardedRecipients { edgeId recipientId note } } }',
        'beaconInvolvement',
      );
      expect(
        app,
        containsPair('myForwardedRecipients', [
          {'edgeId': edgeId, 'recipientId': user, 'note': note},
        ]),
      );
      final rows = jsonRows(
        await fixture().graphqlSuccess(
          share.authorJwt,
          '{ forwardReasonsByBeacon(id: "${share.id}") { recipientId slugs } }',
          'forwardReasonsByBeacon',
        ),
      );
      expect(
        rows.expand((r) => r['slugs']! as List<Object?>),
        unorderedEquals(reasons),
      );
    }

    test(
      'a note edit preserves the edge and taxonomy reasons are refused even when empty',
      () async {
        final id = (await share.edge(user))['id'];
        await check(id, 'Original', []);
        expectApplied(await actor.call(updateShare, 'edit-note', args));
        await check(id, 'Bring a trolley', []);
        for (final slugs in [
          <String>['tools'],
          <String>[],
        ]) {
          final note = slugs.isEmpty ? 'No tools needed' : 'Bring tools';
          expectMcpError(
            await invokeControl(actor, updateShare, {
              ...args,
              'note': note,
              'reasons': slugs,
            }),
            -32602,
          );
          await check(id, 'Bring a trolley', []);
        }
      },
    );

    test(
      'an unknown reason rolls back the note and preserves prior evidence',
      () async {
        final before = await controlState(fixture());
        await invalidSlug(actor, updateShare, {
          ...args,
          'reasons': ['tools', 'not_a_capability'],
        });
        expect(await controlState(fixture()), before);
        await check((await share.edge(user))['id'], 'Original', []);
      },
    );

    for (final denial in ['cancelled', 'another sender', 'unknown recipient']) {
      test(
        'forward update refuses $denial without editing or replacing any edge',
        () async {
          switch (denial) {
            case 'cancelled':
              final id = (await share.edge(user))['id'];
              await fixture().expectMutationSuccess(
                share.authorJwt,
                'mutation { beaconForwardCancel(id: "$id") }',
                'beaconForwardCancel',
              );
            case 'another sender':
              final sender = await share.recipient();
              await share.forward(sender);
              actor = await controlGrant(fixture(), user: sender);
            case 'unknown recipient':
              args['recipient_id'] = await share.recipient();
          }
          final before = await controlState(fixture());
          refused(
            await actor.call(updateShare, 'refused-edit', args),
            code: 'request_unavailable',
          );
          expect(await controlState(fixture()), before);
        },
      );
    }
  },
  // beaconInvolvement fetches the six parts of its projection in parallel.
  connections: 8,
);
