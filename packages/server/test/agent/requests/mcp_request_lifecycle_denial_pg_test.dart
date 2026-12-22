@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/pg_notification_recorder.dart';
import '../grants/agent_grants_pg_fixture.dart'
    show AgentGrantsPgFixture, revokeGrant;
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart' show TrustPeoplePgFixture;
import 'mcp_request_lifecycle_fixture.dart';

/// Start every denial with the same actionable inputs as a successful write.
Future<JsonObject> _prepare(Lifecycle f, String id, String tool) async {
  switch (tool) {
    case stageTool:
      return {'file': picture()};
    case mediaTool:
      final photo = await f.stage(id);
      return media([photo], photo);
    case editTool:
      return {'title': 'New venue'};
    case statusTool:
      return {'status': 'needs_more_help'};
    case unarchiveTool:
      await f.apply(archiveTool, id);
      return {};
    case reopenTool:
      await f.data.closeInApp(id, count: 3);
      return {};
    case extendTool:
    case closeNowTool:
      await f.openReview(id, elapsed: true);
      return {'expected_epoch': await f.epoch(id)};
    default:
      return {};
  }
}

// A refused reopen must leave the author able to act on the same live
// Final check via the read-only state tool, not just keep the row intact.
Future<void> _expectReview(
  Lifecycle f,
  String id,
  KnowledgeViewer viewer,
) async {
  final state = await f.state(id, expand: 'timing', caller: viewer);
  expect(state['status'], 'reviewOpen');
  expect(state['timing'], containsPair('epoch', await f.epoch(id)));
}

Future<void> main() => lifecycleTests('write_safety', (fixture) {
  for (final tool in {...lifecycleWrites, reopenTool}) {
    group(tool, () {
      test(
        'read-only, blocked and revoked grants cannot perform this action',
        () async {
          final f = fixture();
          final id = await f.seed();
          final fields = await _prepare(f, id, tool);
          final blocked = await f.reader(id);
          if (tool == unarchiveTool) {
            await f.apply(archiveTool, id, caller: blocked);
          }
          await TrustPeoplePgFixture(f.api, f.author.id).seedBlock(blocked.id);
          await f.denied(tool, id, fields: fields, caller: blocked);
          final names = listedMcpToolNames(
            await listMcpTools(f.api.probe, f.author.token),
          );
          expect(names, contains(tool));
          await f.api.expectMutationSuccess(
            f.author.jwt,
            revokeGrant(f.author.grant),
            'agentGrantRevoke',
          );
          final before = await f.effects();
          expectMcpUnauthenticated(await f.send(tool, id, fields: fields));
          final reader = await writer(
            f.api,
            f.author.id,
            scopes: ['tentura.read'],
          );
          expect(
            listedMcpToolNames(await listMcpTools(f.api.probe, reader.token)),
            isNot(contains(tool)),
          );
          expectMcpScopeDenial(
            await f.send(tool, id, fields: fields, caller: reader),
            'requests.write',
          );
          expect(await f.effects(), before);
          if (tool == reopenTool) await _expectReview(f, id, reader);
        },
      );

      test(
        'approval, audit, budget and app refresh happen once across retries',
        () async {
          final f = fixture();
          final id = await f.seed();
          final fields = await _prepare(f, id, tool);
          // Reuse the key with a different, otherwise actionable payload.
          // For tools whose only argument is the target (or its epoch),
          // prepare a second real Request before taking the snapshots.
          final changed = switch (tool) {
            editTool => {'title': 'Another venue'},
            statusTool => {'status': 'enough_help'},
            mediaTool => media([], null),
            stageTool => {
              'file': {...picture(), 'name': 'another.png'},
            },
            _ => null,
          };
          final otherId = changed == null ? await f.seed() : id;
          final otherFields = changed ?? await _prepare(f, otherId, tool);
          final isPrivate = privateWrites.contains(tool);
          final gated = destructive.contains(tool);
          final databaseEnv = f.api.oauth.target.databaseEnv;
          final listener = await Connection.open(
            databaseEnv.pgEndpoint,
            settings: databaseEnv.pgEndpointSettings,
          );
          addTearDown(listener.close);
          await listener.execute('LISTEN entity_changes');
          final recorder = PgNotificationRecorder(
            listener.channels['entity_changes'],
          );
          addTearDown(recorder.cancel);
          Future<List<JsonObject>> refreshes() async {
            await recorder.flush(
              sendBarrier: (key) => f.api.oauth.query(
                "SELECT pg_notify('entity_changes',@payload)",
                {
                  'payload': jsonEncode({'entity': 'barrier', 'id': key}),
                },
              ),
            );
            return recorder.messages
                .where((m) => m['entity'] == 'beacon' && m['id'] == id)
                .toList();
          }

          const key = 'publish-change';
          final before = await f.effects();
          expect(await f.author.usage(), 0);
          if (gated) {
            expect(
              expectConfirmationRequired(
                await f.send(tool, id, fields: fields, key: key),
              ),
              key,
            );
            expect(await f.effects(), before);
            expect(await refreshes(), isEmpty);
            expect(await f.author.usage(), 0);
          }
          Future<http.Response> invoke(String request, JsonObject payload) =>
              f.send(tool, request, fields: payload, key: key, confirm: gated);
          final applied = expectApplied(await invoke(id, fields));
          final after = await f.effects();
          expect(after, isNot(before));
          final units = await f.author.usage();
          if (isPrivate) expect(units, 0);
          final messages = await refreshes();
          if (!isPrivate) {
            expect(
              messages,
              isNotEmpty,
              reason: 'Missing Request invalidation',
            );
          }
          final logs = await f.author.rows('agent_operation');
          final log = await f.api.oauth.query(
            'SELECT state FROM public.agent_operation WHERE grant_id=@grant::uuid AND operation_id=@key AND tool=@tool',
            {'key': key, 'grant': f.author.grant, 'tool': tool},
          );
          expect(log.single.single, 'done');
          expect(expectApplied(await invoke(id, fields)), applied);
          expect(await f.author.rows('agent_operation'), logs);
          expect(await f.author.usage(), units);
          expect(await f.effects(), after);
          expect(await refreshes(), messages);
          expectMcpRefusal(
            await invoke(otherId, otherFields),
            'operation_id_reused',
          );
          expect(await f.effects(), after);
          expect(await f.author.usage(), units);
          expect(await refreshes(), messages);
          if (tool == reopenTool) {
            expect((await f.app(id)).status, BeaconStatus.open);
            expect(
              (await f.data.epochs(id)).single['status'],
              ClosureEpochStatus.cancelled.dbValue,
            );
            await _expectReview(f, otherId, f.author);
          }
        },
      );

      if (destructive.contains(tool)) {
        test(
          'declining the confirmation form leaves data and budget untouched',
          () async {
            final f = fixture();
            final id = await f.seed();
            final fields = await _prepare(f, id, tool);
            final before = await f.effects();
            Future<http.Response> form({String? state, JsonObject? answers}) =>
                f.data.privacy.call(
                  f.data.grant,
                  via: f.api.probe,
                  tool: tool,
                  id: 'ask',
                  arguments: {'request_id': id, ...fields},
                  revision: currentMcp,
                  capabilities: formElicitation,
                  requestState: state,
                  inputResponses: answers,
                );
            final result = requireResult(await form());
            expect(result['resultType'], 'input_required');
            expect(await f.effects(), before);
            final question = requireJsonMap(
              result['inputRequests'],
            ).keys.single;
            expectConfirmationRefused(
              await form(
                state: result['requestState']! as String,
                answers: {
                  question: {'action': 'decline'},
                },
              ),
            );
            expect(await f.effects(), before);
            expect(await f.author.usage(), 0);
          },
        );
      }
      if (!privateWrites.contains(tool)) {
        test(
          'an exhausted outward budget prevents even approved changes',
          () async {
            final f = fixture();
            final id = await f.seed();
            final fields = await _prepare(f, id, tool);
            final before = await f.effects();
            if (destructive.contains(tool)) {
              expectConfirmationRequired(
                await f.send(tool, id, fields: fields, key: 'over-limit'),
              );
            }
            await f.api.oauth.query(
              "INSERT INTO public.agent_budget_usage(grant_id,utc_day,units) VALUES (@grant::uuid,(now() AT TIME ZONE 'UTC')::date,200)",
              {'grant': f.author.grant},
            );
            expectMcpRefusal(
              await f.send(
                tool,
                id,
                key: 'over-limit',
                fields: fields,
                confirm: destructive.contains(tool),
              ),
              'rate_limited',
            );
            expect(await f.effects(), before);
            expect(await f.author.usage(), 200);
            if (tool == reopenTool) await _expectReview(f, id, f.author);
          },
        );
      }
    });
  }
  for (final field in ['title', 'description', 'context', 'address_label']) {
    test(
      'a stored private contact email in $field triggers the privacy gate',
      () async {
        final f = fixture();
        const email = 'driver@example.com';
        await importPhantomContact(f.data.privacy, f.author.id, email: email);
        final id = await f.seed();
        final before = await f.effects();
        expectPrivacyRefusal(
          await f.send(
            editTool,
            id,
            fields: {
              field: 'Ask $email for directions',
              if (field == 'address_label') ...{'lat': 52.5, 'long': 13.25},
            },
          ),
          storedContactReason,
          [email],
        );
        expect(await f.effects(), before);
      },
    );
  }
});
