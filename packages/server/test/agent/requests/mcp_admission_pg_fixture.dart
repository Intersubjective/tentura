import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/commitment/commitment_state.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/help_offer_entity.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_respond_pg_fixture.dart';
import 'mcp_share_pg_fixture.dart';

const acceptTool = 'tentura_offer_accept';
const declineTool = 'tentura_offer_decline';
const removeTool = 'tentura_member_remove';
const offerNote = 'I can bring the van on Saturday.';

void expectAdmissionRefused(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  expect(
    toolErrorDetails(result),
    isNot(containsPair('code', 'confirmation_required')),
    reason: response.body,
  );
}

/// One real offer per Request. Set up membership through the app path, never
/// through the MCP tool whose authorization or effect is under test.
final class AdmissionOffer {
  AdmissionOffer._(this.data, this.id, this.author, this.helper);

  final RequestPgFixture data;
  final String id;
  final String author;
  final String helper;

  JsonObject get args => {'request_id': id, 'user_id': helper};

  static Future<AdmissionOffer> create(
    McpPgFixture api, {
    AgentAdmissionMode mode = AgentAdmissionMode.any,
    bool backup = false,
    bool admitted = false,
    bool foreign = false,
  }) async {
    final data = await shareWriter(api, admissionScope: true, mode: mode);
    final id = await data.seed(published: true, foreign: foreign);
    final author = (await data.row(id))['user_id']! as String;
    final helper = await PeopleReadPgFixture(api).createUser('Volunteer');
    final offer = AdmissionOffer._(data, id, author, helper);
    // Give the helper content access without a vote, tie or pre-approval.
    await api.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @helper)
''',
      {'id': id, 'author': author, 'helper': helper},
    );
    if (backup) await offer.setStatus(BeaconStatus.enoughHelp);
    await getIt<HelpOfferCase>().offerHelp(
      beaconId: id,
      userId: helper,
      message: offerNote,
    );
    await offer.expectPending(backup: backup);
    if (admitted) {
      await getIt<CoordinationCase>().acceptHelpOffer(
        beaconId: id,
        offerUserId: helper,
        actorUserId: author,
      );
      expect(await offer.isAdmitted(), isTrue);
    }
    return offer;
  }

  Future<void> setStatus(BeaconStatus status) async {
    final result = await getIt<CoordinationCase>().setBeaconStatus(
      beaconId: id,
      authorUserId: author,
      status: status.smallintValue,
    );
    expect(result.status, status.smallintValue);
  }

  Future<void> expectPending({required bool backup}) async {
    expect(
      (await data.offers(id)).single,
      allOf(
        containsPair('user_id', helper),
        containsPair('status', activeOffer),
        containsPair(
          'offer_kind',
          backup ? HelpOfferKind.backup : HelpOfferKind.normal,
        ),
        containsPair('stake_state', CommitmentStakeState.offered.index),
      ),
    );
    expect(await isAdmitted(), isFalse);
  }

  Future<bool> isAdmitted() async {
    final rows = await data.mcp.oauth.query(
      '''
SELECT room_access FROM public.beacon_participant
WHERE beacon_id = @id AND user_id = @helper
''',
      {'id': id, 'helper': helper},
    );
    return rows.isNotEmpty && rows.single.single == RoomAccessBits.admitted;
  }

  Future<List<JsonObject>> decisions() async => [
    for (final row in await data.mcp.oauth.query(
      '''
SELECT action, actor_user_id, reason FROM public.beacon_help_offer_admission_event
WHERE beacon_id = @id AND offer_user_id = @helper ORDER BY seq
''',
      {'id': id, 'helper': helper},
    ))
      row.toColumnMap(),
  ];

  // Compare entire rows, including identities: a duplicate join, an edit to
  // an existing message or a revoke/reinsert must not look like a no-op.
  Future<Map<String, List<String>>> snapshot() async => {
    for (final table in const [
      'beacon_help_offer',
      'beacon_participant',
      'beacon_help_offer_admission_event',
      'beacon_commitment_event',
      'beacon_activity_event',
      'beacon_room_message',
    ])
      table: [
        for (final row in await data.mcp.oauth.query(
          'SELECT to_jsonb(t)::text FROM public.$table t '
          'WHERE beacon_id = @id ORDER BY 1',
          {'id': id},
        ))
          row.single! as String,
      ],
  };
}
