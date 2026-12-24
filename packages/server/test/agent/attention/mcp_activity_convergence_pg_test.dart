@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/pg_notification_recorder.dart';
import 'mcp_reconcile_fixture.dart';

Future<void> main() async {
  String title(String tool) =>
      '$tool converges in both directions with identical refresh recipients';
  final skip = await inboxEvidenceSkipReason([
    title(setStatus),
    title(tombstone),
  ]);
  await registerGrantTests('activity_sessions', (fixture) {
    late Connection listener;
    late PgNotificationRecorder recorder;
    setUpAll(() async {
      final target = fixture().oauth.target;
      listener = await Connection.open(
        target.databaseEnv.pgEndpoint,
        settings: target.databaseEnv.pgEndpointSettings,
      );
      await listener.execute('LISTEN entity_changes');
      recorder = PgNotificationRecorder(listener.channels['entity_changes']);
    });
    tearDownAll(() async {
      await recorder.cancel();
      await listener.close();
    });
    Future<void> barrier(String token) =>
        fixture().oauth.query("SELECT pg_notify('entity_changes',@payload)", {
          'payload': jsonEncode({'entity': 'barrier', 'id': token}),
        });
    for (final tool in [
      seen,
      unread,
      settle,
      clear,
      dismiss,
      undo,
      setStatus,
      tombstone,
      dismissAccepted,
    ]) {
      final hasura = tool == setStatus || tool == tombstone;
      test(
        title(tool),
        () async {
          final graph = hasura ? await startKnowledgeHasura(fixture()) : null;
          Future<List<String>> exercise({required bool viaApp}) async {
            final target = await ActivityTarget.create(fixture(), tool);
            final v = target.viewer;
            final id = target.receipt;
            final room = target.room;
            final author = await authorOf(fixture(), room);
            await recorder.drain(sendBarrier: barrier);
            if (viaApp) {
              switch (tool) {
                case seen:
                  await v.mutate(
                    'attentionMarkSeen',
                    'attentionMarkSeen(ids:["$id"])',
                  );
                case unread:
                  await v.mutate(
                    'attentionMarkUnread',
                    'attentionMarkUnread(ids:["$id"])',
                  );
                case settle:
                  await v.mutate(
                    'attentionSettle',
                    'attentionSettle(receiptId:"$id",kind:"dismissed")',
                  );
                case clear:
                  await v.appClear({
                    'snapshotToken': target.args['snapshot_token'],
                  });
                case dismiss:
                  await v.mutate(
                    'attentionDismissAll',
                    'attentionDismissAll(operationId:"${generateId('O')}",includeOutcomes:true){status}',
                  );
                case undo:
                  await v.mutate(
                    'attentionUndo',
                    'attentionUndo(operationId:"${target.args['target_operation_id']}",undoToken:"${target.args['undo_token']}"){ restoredReceiptIds }',
                  );
                case dismissAccepted:
                  await v.mutate(
                    'DismissOfferAccepted',
                    'DismissOfferAccepted(beaconId:"$room"){ beaconIds }',
                  );
                case tombstone || setStatus:
                  final field = tool == tombstone
                      ? 'tombstone_dismissed_at:"${DateTime.now().toUtc().toIso8601String()}"'
                      : 'status:${statuses.indexOf('watching')}';
                  final result = await graph!(
                    v,
                    'mutation { update_inbox_item(where:{beacon_id:{_eq:"$room"}},_set:{$field}){affected_rows} }',
                  );
                  expect(
                    result['update_inbox_item'],
                    containsPair('affected_rows', 1),
                  );
              }
            } else {
              await v.apply(tool, target.args);
            }
            await recorder.flush(sendBarrier: barrier);
            final hints = <String>[];
            for (final m in recorder.messages) {
              final users = (m['user_ids'] as List?) ?? [];
              final roles = [
                for (final user in users)
                  switch (user) {
                    _ when user == v.id => 'self',
                    _ when user == author => 'author',
                    _ => fail('Unexpected recipient: $m'),
                  },
              ]..sort();
              hints.add(jsonEncode([m['entity'], m['event'], roles]));
            }
            // Read from the other session: an app change through MCP, an MCP
            // change through the app.
            if (hasura) {
              final row = viaApp
                  ? await v.inboxRow(room)
                  : (await appInbox(graph!, v, room: room)).single;
              if (tool == setStatus) {
                // MCP names the status, the app row carries its number.
                final status = viaApp
                    ? row['status']
                    : statuses[row['status']! as int];
                expect(status, 'watching');
              } else {
                expect(
                  row[viaApp
                      ? 'tombstoneDismissedAt'
                      : 'tombstone_dismissed_at'],
                  isNotNull,
                );
              }
            } else if (tool == dismissAccepted) {
              expect(
                viaApp
                    ? (await v.read(accepted))['requestIds']
                    : await appDismissals(v),
                [room],
              );
            } else {
              final row = viaApp
                  ? await v.receipt(room, id!)
                  : (await v.appHistoryFor(
                      room,
                    )).singleWhere((r) => r['id'] == id);
              switch (tool) {
                case seen:
                  expect(row['seenAt'], isNotNull);
                case unread:
                  expect(row, containsPair('seenAt', null));
                  expect(row, containsPair('clearedAt', null));
                case undo:
                  expect(row, containsPair('clearedAt', null));
                case clear || dismiss:
                  expect(row['clearedAt'], isNotNull);
                case settle:
                  expect(row['settlementKind'], 'dismissed');
              }
            }
            return hints..sort();
          }

          final app = await exercise(viaApp: true);
          expect(await exercise(viaApp: false), app);
        },
        skip: hasura ? skip : null,
      );
    }
    test(
      'concurrent app and MCP clears partition one snapshot without double application',
      () async {
        final room = await FactRoom.create(fixture());
        final v = await actor(fixture(), room.author);
        final ids = await v.infos(room.id, count: 3);
        final token = await v.appCapture(room.id);
        expect(token['receiptIds'], unorderedEquals(ids));
        final both = await Future.wait([
          v.appClear(token),
          v.apply(clear, clearArgs(token)),
        ]);
        expect(
          both.expand((r) => r['appliedReceiptIds']! as List),
          unorderedEquals(ids),
        );
        final app = await v.appHistoryFor(room.id);
        for (final id in ids) {
          final stamp = app.singleWhere((r) => r['id'] == id)['clearedAt'];
          expect(stamp, isNotNull);
          expect((await v.receipt(room.id, id))['clearedAt'], stamp);
        }
      },
    );
  });
}
