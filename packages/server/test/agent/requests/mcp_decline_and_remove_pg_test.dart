@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/coordination/coordination_response_type.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_participants_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

Future<void> main() async {
  await _decisions();
  await removalMembershipTests();
}

Future<void> _decisions() => registerGrantTests('decline_and_remove', (
  fixture,
) {
  for (final (tool, action) in [
    (declineTool, HelpOfferAdmissionAction.decline),
    (removeTool, HelpOfferAdmissionAction.remove),
  ]) {
    group(tool, () {
      late AdmissionOffer offer;
      setUp(() async {
        offer = await AdmissionOffer.create(
          fixture(),
          admitted: tool == removeTool,
        );
      });

      for (final (label, reason) in [
        ('missing', null),
        ('empty', ''),
        ('501-character', 'a' * 501),
      ]) {
        test(
          '$label reason is refused without asking for confirmation',
          () async {
            final data = offer.data;
            final before = await offer.snapshot();
            final response = await data.call(tool, 'invalid-reason', {
              ...offer.args,
              'reason': ?reason,
            });
            // Invalid inputs may fail at schema validation or at the tool.
            // An unknown tool also returns -32602, so check discovery as well.
            final envelope = requireJsonMap(jsonDecode(response.body));
            if (envelope.containsKey('error')) {
              expectMcpError(response, -32602);
            } else {
              expectAdmissionRefused(response);
            }
            expect(await offer.snapshot(), before);
            final tools = listedMcpTools(
              await listMcpTools(data.mcp.probe, data.grant.token),
            );
            expect(
              tools,
              contains(
                allOf(
                  containsPair('name', tool),
                  containsPair(
                    'inputSchema',
                    containsPair('required', contains('reason')),
                  ),
                ),
              ),
            );
          },
        );
      }

      for (final reason in ['x', 'timing', 'a' * 500]) {
        test(
          'confirmation applies ${action.name} and stores the ${reason.length}-character reason',
          () async {
            final data = offer.data;
            final args = {...offer.args, 'reason': reason};
            final before = await offer.snapshot();
            final previous = await offer.decisions();
            final operation = expectConfirmationRequired(
              await data.call(tool, 'decide', args),
            );
            expect(await offer.snapshot(), before);
            expectApplied(
              await data.call(tool, operation, args, confirm: true),
            );
            expect(await offer.decisions(), [
              ...previous,
              {
                'action': action.smallintValue,
                'actor_user_id': offer.author,
                'reason': reason,
              },
            ]);
            expect(await offer.isAdmitted(), isFalse);
            expect(
              (await data.offers(offer.id)).single,
              allOf(
                containsPair('status', withdrawnOffer),
                containsPair('withdraw_reason', isNull),
              ),
            );
          },
        );
      }
    });
  }
});

Future<void> removalMembershipTests() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await registerGrantTests('removal_and_readmission', (fixture) {
    test(
      'removal revokes room access until the app invites the helper back',
      () async {
        final offer = await AdmissionOffer.create(fixture(), admitted: true);
        final author = await offer.viewer(offer.author);
        final graph = await startKnowledgeHasura(fixture());
        final id = offer.id;
        final user = offer.helper;
        final initial = await readMembership(graph, author, id, user);
        await offer.confirm(removeTool, {
          ...offer.args,
          'reason': 'Shift ended',
        });
        final removed = await readMembership(graph, author, id, user);
        final result = await fixture().graphqlSuccess(author.jwt, '''
mutation SetCoordinationResponse {
  setCoordinationResponse(id: "$id", offerUserId: "$user",
    responseType: ${CoordinationResponseType.useful.smallintValue},
    inviteToRoom: true, removeFromRoom: false) { beaconId }
}''', 'setCoordinationResponse');
        expect(result, containsPair('beaconId', id));
        final invited = await readMembership(graph, author, id, user);
        expectMembership(initial, user, admitted: true);
        expectMembership(removed, user, admitted: false);
        expectMembership(invited, user, admitted: true);
      },
      skip: noHasura,
    );
  });
}
