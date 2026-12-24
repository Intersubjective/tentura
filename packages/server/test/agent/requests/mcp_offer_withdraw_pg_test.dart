@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

Future<void> main() => RequestPgFixture.register('offer_withdraw', (fixture) {
  group('Withdrawing a help offer', () {
    test(
      'the schema requires a reason and omission is rejected before confirmation',
      () async {
        final data = fixture();
        final id = await data.seedActiveOffer();
        final before = await data.offers(id);
        final response = await data.call(
          withdrawOfferTool,
          'withdraw-no-reason',
          {
            'request_id': id,
          },
        );

        final rpc = jsonDecode(response.body) as JsonObject;
        expect(
          rpc,
          anyOf(
            containsPair('error', isA<JsonObject>()),
            containsPair(
              'result',
              allOf(
                containsPair('isError', true),
                isNot(
                  containsPair(
                    'structuredContent',
                    containsPair('code', 'confirmation_required'),
                  ),
                ),
              ),
            ),
          ),
          reason: response.body,
        );
        expect(await data.offers(id), before);

        // Only the call with a valid reason can reach the confirmation gate.
        expectConfirmationRequired(
          await data.call(withdrawOfferTool, 'withdraw-with-reason', {
            'request_id': id,
            'reason': 'timing',
          }),
        );
        final tools = listedMcpTools(
          await listMcpTools(data.mcp.probe, data.grant.token),
        );
        final withdrawal = tools.singleWhere(
          (tool) => tool['name'] == withdrawOfferTool,
        );
        expect(
          withdrawal['inputSchema'],
          containsPair('required', contains('reason')),
        );
      },
    );

    test(
      'confirmation withdraws the offer and saves the timing reason',
      () async {
        final data = fixture();
        final id = await data.seedActiveOffer();
        final args = {'request_id': id, 'reason': 'timing'};
        final before = await data.offers(id);
        final pending = expectConfirmationRequired(
          await data.call(withdrawOfferTool, 'withdraw-timing', args),
        );
        expect(await data.offers(id), before);

        expectApplied(
          await data.call(withdrawOfferTool, pending, args, confirm: true),
        );
        expect(
          (await data.offers(id)).single,
          allOf(
            containsPair('user_id', data.owner),
            containsPair('status', withdrawnOffer),
            containsPair('withdraw_reason', 'timing'),
          ),
        );
      },
    );

    test('an unsupported reason cannot withdraw an active offer', () async {
      final data = fixture();
      final id = await data.seedActiveOffer();
      final before = await data.offers(id);
      // Do not mistake a confirmation request for rejection of the reason.
      await data.privacy.setMode(data.grant, AgentConfirmMode.none);
      final response = await data.call(withdrawOfferTool, 'withdraw-bored', {
        'request_id': id,
        'reason': 'bored',
      });
      final result = requireResult(response);
      expect(result['isError'], isTrue, reason: response.body);
      expect(
        result['structuredContent'],
        isNot(containsPair('code', 'confirmation_required')),
      );
      expect(await data.offers(id), before);
    });

    test('a read-only grant cannot withdraw the caller’s offer', () async {
      final data = fixture();
      final id = await data.seedActiveOffer();
      final before = await data.offers(id);
      await data.expectWriteScopeRequired(withdrawOfferTool, {
        'request_id': id,
        'reason': 'timing',
      });
      expect(await data.offers(id), before);
    });
  });
});
