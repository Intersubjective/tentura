@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/pg_wait.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_admission_pg_fixture.dart' show acceptTool;
import 'mcp_request_lifecycle_fixture.dart';

typedef _Action = Future<http.Response> Function();

/// Hold the target row until two distinct backends are waiting. A pair of
/// Futures on the same connection would only exercise serial execution.
Future<List<http.Response>> _race(
  Lifecycle f,
  String id,
  List<_Action> actions,
) async {
  final databaseEnv = f.api.oauth.target.databaseEnv;
  final gate = await Connection.open(
    databaseEnv.pgEndpoint,
    settings: databaseEnv.pgEndpointSettings,
  );
  addTearDown(gate.close);
  late Future<List<http.Response>> pending;
  var overlap = false;
  var finished = false;
  await gate.runTx((tx) async {
    await tx.execute(
      Sql.named('SELECT id FROM public.beacon WHERE id=@id FOR UPDATE'),
      parameters: {'id': id},
    );
    pending = Future.wait(
      actions.map(
        (act) => act().whenComplete(() {
          finished = true;
        }),
      ),
    );
    final clock = Stopwatch()..start();
    while (!finished && clock.elapsed < kStableStateWait) {
      final blockers = await f.api.oauth.query('''
SELECT count(DISTINCT pid) FROM pg_stat_activity
WHERE datname=current_database() AND wait_event_type='Lock' AND state='active'
''');
      if ((blockers.single.single! as int) >= 2) {
        overlap = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
  final responses = await pending.timeout(kCompletionWait);
  expect(
    overlap,
    isTrue,
    reason: 'Both writers must contend on separate PostgreSQL sessions',
  );
  return responses;
}

/// Compare the contested run with just its successful operations on a
/// fresh equivalent Request. Ignore generated IDs and event timestamps.
Future<Map<String, int>> _counts(Lifecycle f) async => {
  for (final table in [
    'beacon_activity_event',
    'beacon_room_message',
    'attention_occurrence',
    'attention_occurrence_recipient',
    'attention_channel_delivery',
    'notification_outbox',
    'inbox_item',
    'beacon_closure',
    'beacon_closure_commit',
    'beacon_participant',
  ])
    table: (await f.author.rows(table)).length,
};

Future<void> main() => lifecycleTests(
  'concurrent_changes',
  (fixture) {
    for (final (left, right) in [
      (cancelTool, acceptTool),
      (deleteTool, acceptTool),
      (closeNowTool, reopenTool),
      (editTool, closeNowTool),
      (statusTool, closeTool),
    ]) {
      test(
        '$left racing $right produces only the effects of a legal serial result',
        () async {
          final f = fixture();
          expect(
            listedMcpToolNames(await listMcpTools(f.api.probe, f.author.token)),
            containsAll([left, right]),
          );
          await f.api.oauth.query(
            '''UPDATE public.agent_grant SET policy=jsonb_set(policy,'{admission_mode}','"any"'::jsonb) WHERE id=@id::uuid''',
            {'id': f.author.grant},
          );
          Future<Map<String, int>> run({List<bool>? control}) async {
            final id = await f.seed();
            final args = <String, JsonObject>{
              editTool: {'title': 'Changed before closing'},
              statusTool: {'status': 'needs_more_help'},
            };
            if (right == acceptTool) {
              final helper = await f.reader(id);
              await getIt<HelpOfferCase>().offerHelp(
                beaconId: id,
                userId: helper.id,
              );
              args[acceptTool] = {'user_id': helper.id};
            } else if (right == closeTool) {
              await f.data.admitCommitters(id);
            } else {
              await f.openReview(id, elapsed: true);
              args[closeNowTool] = {'expected_epoch': await f.epoch(id)};
            }
            final actions = <_Action>[];
            for (final tool in [left, right]) {
              final key = 'race-${f.sequence++}';
              final fields = args[tool] ?? const <String, Object?>{};
              final confirm = destructive.contains(tool) || tool == closeTool;
              if (confirm) {
                expect(
                  expectConfirmationRequired(
                    await f.send(tool, id, key: key, fields: fields),
                  ),
                  key,
                );
              }
              actions.add(
                () => f.send(
                  tool,
                  id,
                  key: key,
                  fields: fields,
                  confirm: confirm,
                ),
              );
            }
            final before = await _counts(f);
            final results = control == null
                ? await _race(f, id, actions)
                : [
                    for (final (i, act) in actions.indexed)
                      if (control[i]) await act(),
                  ];
            final applied = <bool>[];
            for (final response in results) {
              final result = requireResult(response);
              final success = result['isError'] != true;
              if (!success) expectRequestRefused(response);
              applied.add(success);
            }
            final after = await _counts(f);
            final delta = {
              for (final key in before.keys) key: after[key]! - before[key]!,
            };
            if (control != null) {
              expect(applied, everyElement(isTrue));
              return delta;
            }
            final row = await f.data.row(id);
            final epochs = await f.data.epochs(id);
            final won = applied.first;
            if (right == acceptTool || right == reopenTool) {
              expect(applied.where((ok) => ok), hasLength(1));
              if (right == acceptTool) {
                expect(
                  await getIt<CommitmentQueryCase>().everHadCommitter(id),
                  !won,
                );
                expect(
                  row['status'],
                  (!won
                          ? BeaconStatus.open
                          : left == cancelTool
                          ? BeaconStatus.cancelled
                          : BeaconStatus.deleted)
                      .smallintValue,
                );
                expect(epochs, isEmpty);
              } else {
                expect(
                  row['status'],
                  (won ? BeaconStatus.closed : BeaconStatus.open).smallintValue,
                );
                expect(
                  epochs.single['status'],
                  (won
                          ? ClosureEpochStatus.finalized
                          : ClosureEpochStatus.cancelled)
                      .dbValue,
                );
              }
            } else if (left == editTool) {
              expect(applied.last, isTrue);
              expect(
                row['title'],
                won ? 'Changed before closing' : 'Move the community desk',
              );
              expect(row['status'], BeaconStatus.closed.smallintValue);
              await f.denied(editTool, id, fields: {'title': 'After close'});
            } else if (applied.last) {
              // A successful close supersedes any earlier status change.
              expect(row['status'], BeaconStatus.reviewOpen.smallintValue);
              expect(
                epochs.single['status'],
                ClosureEpochStatus.evaluating.dbValue,
              );
              await f.denied(statusTool, id, fields: {'status': 'open'});
            } else {
              // If close lost, the acknowledged change must be visible and
              // no Final check can have been opened, even transiently.
              expect(won, isTrue);
              expect(row['status'], BeaconStatus.needsMoreHelp.smallintValue);
              expect(epochs, isEmpty);
            }
            expect(
              delta,
              await run(control: applied),
              reason: 'A losing write emitted side effects',
            );
            return delta;
          }

          await run();
        },
        timeout: const Timeout(Duration(seconds: 90)),
      );
    }
    for (final tool in [extendTool, closeNowTool]) {
      test(
        '$tool refuses an epoch read before reopen even when the new epoch is ready',
        () async {
          final f = fixture();
          final id = await f.seed();
          await f.openReview(id, elapsed: true);
          final stale = await f.epoch(id);
          await f.apply(reopenTool, id);
          await getIt<ClosureCase>().close(authorId: f.author.id, beaconId: id);
          final current = await f.epoch(id);
          expect(current, greaterThan(stale));
          await f.api.oauth.query(
            "UPDATE public.beacon_closure SET opened_at=now()-interval '49 hours' WHERE beacon_id=@id AND epoch=@epoch",
            {'id': id, 'epoch': current},
          );
          await f.denied(tool, id, fields: {'expected_epoch': stale});
          await f.apply(tool, id, fields: {'expected_epoch': current});
          final live = (await f.data.epochs(id)).last;
          if (tool == extendTool) {
            expect(live['extensions_used'], 1);
          } else {
            expect(live['status'], ClosureEpochStatus.finalized.dbValue);
          }
        },
      );
    }
  },
  connections: 5,
  admission: true,
);
