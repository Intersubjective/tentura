import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/request_success_confirmation.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const closeTool = 'tentura_request_close';

extension RequestClosureFixture on RequestPgFixture {
  // A voter needs two colleagues to choose between. Admit three helpers for
  // a live Final check, unlike the one- and two-person immediate settlements.
  Future<List<String>> admitCommitters(String id, {int count = 3}) async {
    final people = PeopleReadPgFixture(mcp);
    final helpers = <String>[];
    for (var i = 0; i < count; i++) {
      final helper = await people.createUser('Desk mover $i');
      await mcp.oauth.query(
        '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @helper)
''',
        {'id': id, 'author': owner, 'helper': helper},
      );
      await getIt<HelpOfferCase>().offerHelp(beaconId: id, userId: helper);
      await getIt<CoordinationCase>().acceptHelpOffer(
        beaconId: id,
        offerUserId: helper,
        actorUserId: owner,
      );
      helpers.add(helper);
    }
    expect(
      await getIt<CommitmentQueryCase>().everAcknowledgedUserIds(id),
      unorderedEquals(helpers),
    );
    return helpers;
  }

  // Seed terminal and review states independently of the MCP tools.
  Future<void> closeInApp(String id, {required int count}) async {
    await admitCommitters(id, count: count);
    await getIt<ClosureCase>().close(authorId: owner, beaconId: id);
  }

  Future<List<Map<String, Object?>>> epochs(String id) async => [
    for (final row in await mcp.oauth.query(
      '''
SELECT to_jsonb(c)::text FROM public.beacon_closure c
WHERE beacon_id = @id ORDER BY epoch
''',
      {'id': id},
    ))
      requireJsonMap(jsonDecode(row.single! as String)),
  ];

  Future<SuccessConfirmation> confirmation(String id) => readConfirmation(
    getIt<ClosureRepositoryPort>() as ClosureSuccessPort,
    id,
  );

  Future<http.Response> confirmClose(
    String id, {
    bool forms = false,
    bool? successConfirmed,
  }) async {
    final operation = 'close-$id';
    final args = {
      'request_id': id,
      'success_confirmed': ?successConfirmed,
    };
    final before = await row(id);
    final first = await privacy.call(
      grant,
      via: mcp.probe,
      tool: closeTool,
      id: operation,
      arguments: args,
      revision: forms ? currentMcp : legacyMcp,
      capabilities: forms ? formElicitation : null,
    );
    expect(await row(id), before, reason: 'Close must wait for confirmation');
    expect(await epochs(id), isEmpty);
    expect(await confirmation(id), (pending: false, published: false));

    final result = requireResult(first);
    if (result['resultType'] == 'input_required') {
      expect(forms, isTrue, reason: 'Only a form-capable client can answer');
      final requests = requireJsonMap(result['inputRequests']);
      final challenge = requests.entries.single;
      final embedded = requireJsonMap(challenge.value);
      expect(embedded['method'], 'elicitation/create');
      final params = requireJsonMap(embedded['params']);
      expect(params['mode'], 'form');
      final schema = requireJsonMap(params['requestedSchema']);
      expect(
        requireJsonMap(schema['properties'])['confirm'],
        containsPair('type', 'boolean'),
      );
      expect(
        result['requestState'],
        isA<String>().having((s) => s, 'state', isNotEmpty),
      );
      return privacy.call(
        grant,
        via: mcp.probe,
        tool: closeTool,
        id: operation,
        arguments: args,
        revision: currentMcp,
        capabilities: formElicitation,
        requestState: result['requestState']! as String,
        inputResponses: {
          challenge.key: {
            'action': 'accept',
            'content': {'confirm': true},
          },
        },
      );
    }

    expect(forms, isFalse, reason: 'Form-capable clients need input_required');
    final pending = expectConfirmationRequired(first);
    expect(pending, operation);
    return call(closeTool, pending, args, confirm: true);
  }
}

void expectReportedStatus(http.Response response, BeaconStatus expected) {
  final result = expectApplied(response);
  final content = requireJsonMap(result['structuredContent']);
  expect(content['code'], isNot('confirmation_required'));
  // Request update uses snake_case on the wire; the domain calls it reviewOpen.
  expect(
    content['status'] ?? content['state'],
    isIn([
      expected.name,
      if (expected == BeaconStatus.reviewOpen) 'review_open',
    ]),
    reason: response.body,
  );
}

void expectRequestRefused(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  expect(
    toolErrorDetails(result),
    isNot(containsPair('code', 'confirmation_required')),
    reason: response.body,
  );
}
