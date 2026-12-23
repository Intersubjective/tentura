@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart'
    show AgentGrantsPgFixture, revokeGrant;
import '../mcp/mcp_coverage_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart' show TrustPeoplePgFixture;
import 'mcp_reconcile_fixture.dart';

/// Takes the caller's access to the target's Request away. A share ends when
/// its author blocks the recipient; a member is removed from the room.
Future<ActivityTarget> _withoutAccess(McpPgFixture api, String tool) async {
  if (tool == updateSeen || tool == peopleSeen) {
    final room = await FactRoom.create(api);
    final v = await actor(api, await room.invite());
    final ids = {'b': room.id, 'u': v.id};
    if (tool == peopleSeen) {
      await promoteSteward(api, room, v.id);
    }
    final author = await actor(api, room.author);
    await author.mutate(
      'BeaconRoomNowLineUpdate',
      'BeaconRoomNowLineUpdate(beaconId:"${room.id}",text:"New meeting",baseRevision:0){ updatedBy }',
    );
    await v.apply(tool, request(room.id));
    for (final (table, column) in [
      ('beacon_steward', 'user_id'),
      ('beacon_participant', 'user_id'),
      ('beacon_forward_edge', 'recipient_id'),
      ('beacon_update_seen', 'user_id'),
      ('beacon_people_seen', 'user_id'),
    ]) {
      await api.oauth.query(
        'DELETE FROM public.$table WHERE beacon_id=@b AND $column=@u',
        ids,
      );
    }
    return ActivityTarget(v, room.id, request(room.id));
  }
  final t = await ActivityTarget.create(api, tool);
  await TrustPeoplePgFixture(
    api,
    await authorOf(api, t.room),
  ).seedBlock(t.viewer.id);
  return t;
}

Future<void> main() => registerGrantTests('activity_denials', (fixture) {
  // Each command, with other arguments it could act on under the same key.
  // Reconcile takes no arguments, so its key cannot be reused differently.
  for (final tool in activityWrites) {
    test(
      '$tool acts once per operation_id, privately and unapproved',
      () async {
        final t = await ActivityTarget.create(fixture(), tool);
        final v = t.viewer;
        const key = {'operation_id': 'evening-triage'};
        final initial = await storedState(v);
        final first = await v.read(tool, {...key, ...t.args});
        expect(await storedState(v), isNot(initial));
        await rewind(t, tool);
        final before = await storedState(v);
        expect(await v.read(tool, {...key, ...t.args}), first);
        expect(await storedState(v), before);
        if (tool != reconcile) {
          final other = tool == allSeen
              ? <String, Object?>{'surface': 'myWork'}
              : tool == dismiss
              ? <String, Object?>{'include_outcomes': false}
              : (await ActivityTarget.create(fixture(), tool)).args;
          final prepared = await storedState(v);
          expectMcpRefusal(
            await v.call(tool, {...key, ...other}),
            'operation_id_reused',
          );
          expect(await storedState(v), prepared);
        }
        expect(await v.usage(), 0, reason: 'No outward budget is spent');
      },
    );

    test('$tool needs its documented scope and a live grant', () async {
      final api = fixture();
      final t = await ActivityTarget.create(api, tool);
      final owner = t.viewer;
      final inventory = readInventory();
      final descriptor = actionDescriptors(inventory)[tool];
      expect(descriptor, isNotNull, reason: '$tool is not documented');
      final scope = names(descriptor!, 'scopes').single;
      expect(authorizeScopes, contains(scope));
      final limited = await KnowledgeViewer.create(
        api,
        owner.id,
        scopes: [...authorizeScopes]..remove(scope),
      );
      final args = {'operation_id': generateId('O'), ...t.args};
      final before = await storedState(owner);
      expect(
        listedMcpToolNames(await listMcpTools(api.probe, owner.token)),
        contains(tool),
      );
      expect(
        listedMcpToolNames(await listMcpTools(api.probe, limited.token)),
        isNot(contains(tool)),
      );
      expectMcpScopeDenial(await limited.call(tool, args), scope);
      expect(await storedState(owner), before);
      await api.expectMutationSuccess(
        owner.jwt,
        revokeGrant(owner.grant),
        'agentGrantRevoke',
      );
      expectMcpUnauthenticated(await owner.call(tool, args));
      expect(await storedState(owner), before);
    });

    test('$tool requires an operation_id', () async {
      final t = await ActivityTarget.create(fixture(), tool);
      final before = await storedState(t.viewer);
      invalidParams(await t.viewer.call(tool, t.args));
      expect(await storedState(t.viewer), before);
    });
  }

  // Commands that name a Request refuse; those that name a receipt answer as
  // for a receipt that never existed.
  for (final tool in [
    requestSeen,
    updateSeen,
    peopleSeen,
    setStatus,
    tombstone,
    dismissAccepted,
  ]) {
    test('$tool cannot tell a lost Request from an unknown one', () async {
      final t = await _withoutAccess(fixture(), tool);
      final before = await storedState(t.viewer);
      final lost = await t.viewer.refused(tool, t.args);
      expect(await storedState(t.viewer), before);
      expect(
        await t.viewer.refused(tool, {
          ...t.args,
          'request_id': generateId('B'),
        }),
        lost,
      );
    });
  }
  for (final (tool, lostBy) in [
    (inbox, setStatus),
    (updateReaders, updateSeen),
  ]) {
    test('$tool cannot tell a lost Request from an unknown one', () async {
      final t = await _withoutAccess(fixture(), lostBy);
      expect(
        denial(await t.viewer.call(tool, request(t.room))),
        denial(await t.viewer.call(tool, request(generateId('B')))),
      );
    });
  }
  for (final tool in [seen, unseen, unread]) {
    test('$tool ignores a receipt whose Request became unreadable', () async {
      final t = await _withoutAccess(fixture(), tool);
      final before = await storedState(t.viewer);
      final lost = await t.viewer.apply(tool, t.args);
      expect(lost['changed'], 0);
      expect(await storedState(t.viewer), before);
      expect(await t.viewer.apply(tool, receiptIds(generateId('N'))), lost);
    });
  }
  test(
    'settling another account’s obligation answers as for an unknown receipt',
    () async {
      final t = await ActivityTarget.create(fixture(), settle);
      final stranger = await actor(
        fixture(),
        await PeopleReadPgFixture(fixture()).createUser('Neighbour'),
      );
      final before = await storedState(t.viewer);
      // Both may refuse or report no change, but never differ.
      Future<Object?> outcome(String receipt) async {
        final reply = await stranger.call(settle, {
          'operation_id': generateId('O'),
          'receipt_id': receipt,
          'kind': 'dismissed',
        });
        return reply.body.replaceAll(receipt, 'receipt');
      }

      final unknown = await outcome(generateId('N'));
      expect(await outcome(t.receipt!), unknown);
      expect(await storedState(t.viewer), before);
      expect((await t.viewer.apply(settle, t.args))['changed'], 1);
    },
  );
  for (final tool in [clear, undo, allSeen, dismiss]) {
    test('$tool leaves receipts of an unreadable Request alone', () async {
      final api = fixture();
      final t = await _withoutAccess(api, tool);
      final own = await t.viewer.forwarded();
      final visible = await t.viewer.info(own.id);
      final hidden = await storedReceipt(api, t.receipt!);
      final result = await t.viewer.apply(
        tool,
        tool == allSeen ? const {} : t.args,
      );
      expect(
        await storedReceipt(api, t.receipt!),
        hidden,
      );
      if (tool == clear || tool == undo) {
        expect(
          result[tool == undo ? 'restoredReceiptIds' : 'appliedReceiptIds'],
          isEmpty,
        );
      } else {
        // The sweep itself ran: what the caller can still read is covered.
        final row = await t.viewer.receipt(own.id, visible);
        expect(row[tool == allSeen ? 'seenAt' : 'clearedAt'], isNotNull);
      }
    });
  }
});
