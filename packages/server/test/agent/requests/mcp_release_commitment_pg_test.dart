@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/commitment/commitment_state.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_participants_fixture.dart';

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await registerGrantTests('release_commitment', (fixture) {
    String tool() => ParticipantAction.release.tool;
    for (final length in [1, 500]) {
      test(
        'release with a $length-character reason ends the commitment and removes room access',
        () async {
          final offer = await AdmissionOffer.create(fixture(), admitted: true);
          expect(
            (await offer.appOffer())['stakeState'],
            CommitmentStakeState.acknowledged.index,
          );
          final reason = 'r' * length;
          await offer.confirm(tool(), {...offer.args, 'reason': reason});
          final row = await offer.appOffer();
          expect(row['stakeState'], CommitmentStakeState.released.index);
          final author = await offer.viewer(offer.author);
          final graph = await startKnowledgeHasura(fixture());
          final membership = await readMembership(
            graph,
            author,
            offer.id,
            offer.helper,
          );
          final offers = await readRows(
            author,
            ParticipantAction.offers,
            offer.id,
          );
          final released = offers.singleWhere(
            (r) => field(r, 'userId') == offer.helper,
          );
          expect(field(released, 'stakeState'), row['stakeState']);
          expectMembership(membership, offer.helper, admitted: false);
        },
        skip: noHasura,
      );
    }
    test(
      'a fresh release is refused after the app has ended the commitment',
      () async {
        final offer = await AdmissionOffer.create(fixture(), admitted: true);
        expect(await offer.isAdmitted(), isTrue);
        final jwt = await fixture().humanJwt(user: offer.author);
        final result = await fixture().graphqlSuccess(jwt, '''
mutation BeaconReleaseCommitment {
  releaseCommitment(id: "${offer.id}", offerUserId: "${offer.helper}",
    reason: "Shift complete") { beaconId }
}''', 'releaseCommitment');
        expect(result, containsPair('beaconId', offer.id));
        final released = await offer.appOffer();
        expect(released['stakeState'], CommitmentStakeState.released.index);
        // A new decision, not an operation_id retry of a successful MCP call.
        await offer.expectRejectedWrite(tool(), {
          ...offer.args,
          'reason': 'Second release',
        });
        expect(await offer.appOffer(), released);
      },
    );

    test('a recipient with no offer has no commitment to release', () async {
      final offer = await AdmissionOffer.create(fixture(), admitted: true);
      final recipient = await offer.recipient('Recipient');
      expect(
        (await offer.appOffers()).map((row) => row['userId']),
        isNot(contains(recipient)),
      );
      await offer.expectRejectedWrite(tool(), {
        'request_id': offer.id,
        'user_id': recipient,
        'reason': 'No commitment',
      });
    });

    for (final (label, admitted, length) in [
      ('empty reason', true, 0),
      ('oversized reason', true, 501),
      ('unacknowledged offer', false, 1),
    ]) {
      test(
        'release refuses an $label without changing participation',
        () async {
          final offer = await AdmissionOffer.create(
            fixture(),
            admitted: admitted,
          );
          await offer.expectRejectedWrite(tool(), {
            ...offer.args,
            'reason': 'x' * length,
          });
        },
      );
    }
  });
}
