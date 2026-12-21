@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_participants_fixture.dart';
import 'mcp_respond_pg_fixture.dart';

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await registerGrantTests('decline_remaining', (fixture) {
    String tool() => ParticipantAction.declineRest.tool;
    for (final length in [0, 1, 500, 501]) {
      final valid = length == 1 || length == 500;
      test(
        valid
            ? 'a $length-character reason declines only pending ordinary offers'
            : 'a $length-character reason cannot decline any offers',
        () async {
          final offer = await AdmissionOffer.create(fixture());
          final pending = [offer.helper, await offer.volunteer('Second')];
          final admitted = await offer.volunteer('Driver', admit: true);
          await offer.setStatus(BeaconStatus.enoughHelp);
          final backup = await offer.volunteer('Backup');
          final reason = 'a' * length;
          final args = {'request_id': offer.id, 'reason': reason};
          if (!valid) {
            await offer.expectRejectedWrite(tool(), args);
            return;
          }
          // Compare with the app case on an independent, equivalent Request.
          final control = await offer.data.seed(published: true);
          final coordination = getIt<CoordinationCase>();
          for (final user in [...pending, admitted]) {
            await offer.forwardTo(control, user);
            await getIt<HelpOfferCase>().offerHelp(
              beaconId: control,
              userId: user,
              message: offerNote,
            );
          }
          await coordination.acceptHelpOffer(
            beaconId: control,
            offerUserId: admitted,
            actorUserId: offer.author,
          );
          await coordination.setBeaconStatus(
            beaconId: control,
            authorUserId: offer.author,
            status: BeaconStatus.enoughHelp.smallintValue,
          );
          await offer.forwardTo(control, backup);
          await getIt<HelpOfferCase>().offerHelp(
            beaconId: control,
            userId: backup,
            message: offerNote,
          );
          final expected = await coordination.declineRemainingHelpOffers(
            beaconId: control,
            actorUserId: offer.author,
            reason: reason,
          );
          expect(expected, pending.length);
          // CoordinationCase.declineRemainingHelpOffers selects pending
          // ordinary offers only. Compare the backup to the app control too.
          final controlRows = await coordination.helpOffersWithCoordination(
            beaconId: control,
            viewerId: offer.author,
          );
          final controlBackup = controlRows.singleWhere(
            (r) => r.userId == backup,
          );
          final result = await offer.confirm(tool(), args);
          final output = result['structuredContent']! as JsonObject;
          expect(output['declined_count'], expected);
          final rows = await offer.appOffers();
          for (final user in pending) {
            final row = rows.singleWhere((row) => row['userId'] == user);
            expect(row['status'], withdrawnOffer);
            expect(row['lastDeclineReason'], reason);
          }
          expect(
            rows.singleWhere((row) => row['userId'] == backup)['status'],
            controlBackup.status,
          );
          final graph = await startKnowledgeHasura(fixture());
          final author = await offer.viewer(offer.author);
          expect(await appRoster(graph, author, offer.id), [admitted]);
        },
        skip: valid ? noHasura : null,
      );
    }
  });
}
