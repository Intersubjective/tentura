import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/help_offer_end.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_people_labels.dart';

void main() {
  for (final (locale, author, helping, offered, ended) in const [
    (
      Locale('en'),
      'Author',
      'Helping',
      'Offered help',
      'Participation ended',
    ),
    (
      Locale('ru'),
      'Автор',
      'Помогает',
      'Предлагает помощь',
      'Участие завершено',
    ),
  ]) {
    test('${locale.languageCode}: one status line per person', () {
      final l10n = lookupL10n(locale);
      String? line({
        HelpOfferEndKind endKind = HelpOfferEndKind.none,
        CommitmentStakeState stake = CommitmentStakeState.none,
        bool admitted = false,
        bool offer = false,
        int? role,
        int? status,
      }) => beaconPeopleCardStatusLine(
        l10n,
        endKind: endKind,
        stakeState: stake,
        isAdmitted: admitted,
        isOffer: offer,
        role: role,
        status: status,
      );

      expect(line(role: BeaconParticipantRoleBits.author), author);
      // A plain helper is not called «Helper»: the status says it.
      expect(
        line(
          admitted: true,
          stake: CommitmentStakeState.acknowledged,
          role: BeaconParticipantRoleBits.helper,
          status: BeaconParticipantStatusBits.committed,
        ),
        helping,
      );
      expect(
        line(
          admitted: true,
          role: BeaconParticipantRoleBits.steward,
          status: BeaconParticipantStatusBits.committed,
        ),
        '${l10n.beaconPeopleRoleSteward} · $helping',
      );
      expect(line(offer: true), offered);
      expect(
        line(
          endKind: HelpOfferEndKind.participationEnded,
          stake: CommitmentStakeState.released,
          role: BeaconParticipantRoleBits.helper,
          status: BeaconParticipantStatusBits.withdrawn,
        ),
        ended,
      );
      expect(line(), isNull);
    });
  }
}
