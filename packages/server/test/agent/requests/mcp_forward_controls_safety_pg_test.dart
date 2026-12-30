@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/quiet_forwards_case.dart';

import '../../../../client/test/support/forward_removal_contract.dart';
import '../../../tool/mcp_conformance/probe.dart' show requireResult;
import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../budget/agent_budget_pg_fixture.dart' show AgentBudgetPgFixture;
import '../mcp/mcp_people_read_pg_fixture.dart' show PeopleReadPgFixture;
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_forward_controls_fixture.dart';
import 'mcp_forward_reads_fixture.dart' show inboundTool, treeTool;

Future<void> main() => registerGrantTests('targeted_forwarding', (fixture) {
  late RequestPgFixture actor;
  setUp(
    () async => actor = await controlGrant(fixture(), scopes: authorizeScopes),
  );

  for (final reverse in [false, true]) {
    test(
      'a block by the ${reverse ? 'recipient' : 'sender'} prevents direct sharing and offered delivery',
      () async {
        final api = fixture();
        final share = await ForwardShare.create(api);
        final saved = await SavedForward.save(share);
        await saved.link();
        final user = saved.user;
        await api.oauth.query(
          '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@from, @to, @from)
''',
          {
            'from': reverse ? user : grantOwner,
            'to': reverse ? grantOwner : user,
          },
        );
        final result =
            expectApplied(
                  await actor.call('tentura_request_share', 'blocked-share', {
                    'request_id': share.id,
                    'recipients': [user],
                  }),
                )['structuredContent']!
                as JsonObject;
        expect(result['delivered'], isEmpty);
        final skipped = jsonRows(result['skipped']).single;
        expect(skipped['id'] ?? skipped['recipient_id'], user);
        expect(skipped['reason'], 'blocked');
        expect(await edgesFor(share), isEmpty);
        refused(
          await actor.call(confirmOffer, 'blocked-offer', saved.confirmation),
          code: 'request_unavailable',
        );
        expect(await edgesFor(share), isEmpty);
        expect((await saved.row())['state'], isNot('delivered'));
      },
    );
  }

  test(
    'repeated routing mute calls never cost a unit or change delivery state',
    () async {
      final args = await controlTarget(actor, setMute);
      final before = await controlState(fixture());
      final error = expectUnknownTool(
        await actor.call(setMute, 'apply-once', args),
      );
      expect(await controlState(fixture()), before);
      expect(
        expectUnknownTool(await actor.call(setMute, 'apply-once', args)),
        error,
      );
      expect(await controlState(fixture()), before);
    },
  );
  test(
    'routing mutes are unknown even with missing, list or wildcard targets',
    () async {
      final before = await controlState(fixture());
      for (final slug in [
        null,
        ['transport'],
        '*',
      ]) {
        expectUnknownTool(
          await invokeControl(actor, setMute, {'slug': ?slug, 'muted': true}),
        );
        expect(await controlState(fixture()), before);
      }
    },
  );
  for (final entry in controls.entries) {
    final tool = entry.key;
    test(
      '$tool returns the original result on retry without repeating its effects',
      () async {
        final api = fixture();
        final args = await controlTarget(actor, tool);
        final budget = AgentBudgetPgFixture(api.oauth);
        final before = await controlState(api);
        final result = expectApplied(
          await actor.call(tool, 'apply-once', args),
        );
        final after = await controlState(api);
        expect(after, isNot(before));
        final charged = await budget.usage(actor.grant);
        final replay = expectApplied(
          await actor.call(tool, 'apply-once', args),
        );
        expect(replay, result);
        final repeated = await controlState(api);
        for (final table in const [
          'beacon_forward_edge',
          'attention_occurrence',
          'attention_occurrence_recipient',
          'notification_outbox',
          'attention_channel_delivery',
        ]) {
          expect(
            repeated[table],
            hasLength(after[table]!.length),
            reason: '$tool duplicated $table',
          );
        }
        expect(
          await budget.usage(actor.grant),
          charged,
          reason: '$tool charged twice',
        );
        expect(repeated, after);
        if (tool == confirmOffer) {
          final edges = await api.oauth.query(
            'SELECT recipient_id, note FROM public.beacon_forward_edge WHERE beacon_id = @id',
            {'id': args['request_id']},
          );
          expect(edges.single[1], savedNote);
          final receipts = await api.oauth.query(
            '''
SELECT e.id FROM public.attention_occurrence e
JOIN public.attention_occurrence_recipient r ON r.occurrence_id = e.id
WHERE r.account_id = @user AND e.event_type = 'relayReceived'
''',
            {'user': edges.single[0]},
          );
          expect(receipts, hasLength(1));
        }
      },
    );

    test(
      '$tool rejects missing, list and wildcard targets before making changes',
      () async {
        await discover(actor, tool); // Unknown tools also give -32602.
        final args = await controlTarget(actor, tool);
        final before = await controlState(fixture());
        for (final key in entry.value) {
          for (final invalid in [
            {...args}..remove(key),
            {
              ...args,
              key: [args[key]],
            },
            {...args, key: '*'},
          ]) {
            expectMcpError(await invokeControl(actor, tool, invalid), -32602);
            expect(await controlState(fixture()), before, reason: '$tool $key');
          }
        }
      },
    );
  }

  test(
    'discovery has no broadcast action and a share never expands to other eligible people',
    () async {
      final tools = listedMcpTools(
        await listMcpTools(actor.mcp.probe, actor.grant.token),
      );
      final actions = tools.where(
        (t) =>
            t['kind'] != 'read' &&
            RegExp(
              r'_(forward|forwarding|share|broadcast|blast)(_|$)',
            ).hasMatch(t['name']! as String),
      );
      expect(
        actions.map((t) => t['name']),
        unorderedEquals([
          'tentura_request_share',
          'tentura_share_cancel',
          updateShare,
          confirmOffer,
          dismissOffer,
          revokeApproval,
          openForwarding,
          markRead,
        ]),
      );
      final share = await ForwardShare.create(fixture());
      final selected = await share.recipient();
      await share.recipient();
      final result = expectApplied(
        await actor.call('tentura_request_share', 'selected', {
          'request_id': share.id,
          'recipients': [selected],
        }),
      );
      expect(
        result['structuredContent'],
        containsPair('delivered', [selected]),
      );
      expect((await edgesFor(share)).single['recipient_id'], selected);
    },
  );

  test(
    'the sender’s agent cannot tell a forward delivered quietly from a usual one, whatever its recipient does with it',
    () async {
      final api = fixture();
      await PeopleReadPgFixture(api).installForwardGraph();

      /// Everything the sender’s agent is told about one share, with the
      /// recipient, the Request and every other identity numbered.
      Future<Map<String, Object?>> life({required bool quietly}) async {
        final share = await ForwardShare.create(api);
        final user = await share.recipient();
        if (quietly) {
          await getIt<QuietForwardsCase>().quietSender(
            userId: user,
            senderId: grantOwner,
          );
        }
        final numbers = {share.id: 0, user: 1};
        Object? comparable(http.Response response) => jsonDecode(
          jsonEncode(
                requireResult(response)['structuredContent'],
              )
              .replaceAll(
                RegExp(r'\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d[\d.]*Z?'),
                'a time',
              )
              .replaceAllMapped(
                RegExp(r'\b[A-Z]{1,2}[0-9a-f]{12}\b'),
                (match) =>
                    'id ${numbers.putIfAbsent(match[0]!, () => numbers.length)}',
              ),
        );
        final seen = <String, Object?>{};
        Future<void> look(String moment) async {
          for (final tool in [
            treeTool,
            inboundTool,
            'tentura_request_forward_candidates',
          ]) {
            final response = await callPeopleReadTool(
              api,
              actor.grant.token,
              tool,
              {
                'request_id': share.id,
                if (tool.endsWith('candidates')) 'candidate_id': user,
              },
            );
            expect(requireResult(response)['isError'], isNot(true));
            seen['$moment: $tool'] = comparable(response);
          }
        }

        seen['the share'] = comparable(
          await actor.call('tentura_request_share', 'share-${share.id}', {
            'request_id': share.id,
            'recipients': [user],
          }),
        );
        final edge = (await edgesFor(share)).single;
        expect(edge['quiet_delivery'], quietly);
        await look('shared');
        expect('${seen['shared: $treeTool']}', contains('id 1'));

        final jwt = await api.humanJwt(user: user);
        await api.expectMutationSuccess(
          jwt,
          'mutation { beaconForwardMarkRead(id: "${share.id}") }',
          'beaconForwardMarkRead',
        );
        await look('opened');
        expect(seen['opened: $treeTool'], isNot(seen['shared: $treeTool']));

        final removed =
            (await api.graphqlSuccess(
                  jwt,
                  'mutation { '
                  '${RemovalWire.field(RemovalWire.remove, share.id)} }',
                  RemovalWire.remove.operation,
                ))!
                as Map;
        await look('removed');
        await api.graphqlSuccess(
          jwt,
          'mutation { ${RemovalWire.field(
            RemovalWire.upgrade,
            removed[RemovalWire.decision]! as String,
          )} }',
          RemovalWire.upgrade.operation,
        );
        await look('not for me');
        for (final tool in [treeTool, inboundTool]) {
          expect(seen['not for me: $tool'], seen['removed: $tool']);
        }
        return seen;
      }

      final usual = await life(quietly: false);
      final quiet = await life(quietly: true);
      for (final part in usual.keys) {
        expect(quiet[part], usual[part], reason: part);
      }
    },
  );
});
