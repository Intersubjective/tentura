@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_participants_fixture.dart';

Future<void> main() => registerGrantTests('role_label', (fixture) {
  test(
    'the author’s label is shown verbatim on the selected helper only',
    () async {
      final offer = await AdmissionOffer.create(fixture(), admitted: true);
      final other = await offer.volunteer('Second volunteer');
      final original = (await offer.appOffers()).singleWhere(
        (r) => r['userId'] == other,
      )['roleLabel'];
      final tool = ParticipantAction.label.tool;
      await offer.data.privacy.setMode(
        offer.data.grant,
        AgentConfirmMode.allOutward,
      );
      const label = 'Водитель / Driver';
      final args = {...offer.args, 'role_label': label};
      await offer.confirm(tool, args);
      final rows = await offer.appOffers();
      expect(
        rows.singleWhere((r) => r['userId'] == offer.helper)['roleLabel'],
        label,
      );
      expect(
        rows.singleWhere((r) => r['userId'] == other)['roleLabel'],
        original,
      );
      final helper = await offer.viewer(offer.helper);
      final own = await readRows(helper, ParticipantAction.mine, offer.id);
      expect(field(own.single, 'roleLabel'), label);
    },
  );
});
