@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/coordination/coordination_response_type.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';

import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_participants_fixture.dart';

Future<void> main() => registerGrantTests('coordination_response', (fixture) {
  test(
    'the author’s response is visible in the app without an implicit room invitation',
    () async {
      final offer = await AdmissionOffer.create(fixture());
      final tool = ParticipantAction.respond.tool;
      await offer.data.privacy.setMode(
        offer.data.grant,
        AgentConfirmMode.allOutward,
      );
      expect((await offer.appOffer())['responseType'], isNull);
      final type = CoordinationResponseType.needCoordination.smallintValue;
      await offer.confirm(tool, {
        ...responseArgs(offer),
        'response_type': type,
      });
      expect((await offer.appOffer())['responseType'], type);
      expect(await offer.isAdmitted(), isFalse);
    },
  );

  test(
    'an unknown response type is invalid params and changes nothing',
    () async {
      final offer = await AdmissionOffer.create(fixture());
      await offer.expectRejectedWrite(ParticipantAction.respond.tool, {
        ...responseArgs(offer),
        'response_type': 999,
      }, invalidParams: true);
    },
  );

  test('a closed Request cannot receive a new response', () async {
    final offer = await AdmissionOffer.create(fixture());
    await getIt<ClosureCase>().close(
      authorId: offer.author,
      beaconId: offer.id,
    );
    expect(
      (await offer.data.row(offer.id))['status'],
      BeaconStatus.closed.smallintValue,
    );
    await offer.expectRejectedWrite(
      ParticipantAction.respond.tool,
      responseArgs(offer),
    );
  });
});
