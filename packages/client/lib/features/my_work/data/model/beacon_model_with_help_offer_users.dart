import 'package:tentura/data/model/user_model.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/pending_help_offer.dart';
import 'package:tentura/features/beacon/data/model/beacon_model_with_admitted_helpers.dart';

import '../gql/_g/beacon_model_with_help_offer_users.data.gql.dart';

extension type const BeaconModelWithHelpOfferUsers(
  GBeaconModelWithHelpOfferUsers i
)
    implements GBeaconModelWithHelpOfferUsers {
  Beacon toEntity() {
    final withHelpers = BeaconModelWithAdmittedHelpers(i).toEntity();
    final offerUsers = <Profile>[
      for (final row in i.help_offers) (row.user as UserModel).toEntity(),
    ];
    final admitted = {
      for (final row in i.decision_admitted_helpers)
        if (row.user case final user?) user.id,
    };
    return withHelpers.copyWith(
      helpOfferUsers: offerUsers,
      helpOfferDecisions: <String, HelpOfferDecision>{
        for (final (index, row) in i.help_offers.indexed)
          offerUsers[index].id: (
            backup: row.offer_kind == helpOfferBackupKind,
            withdrawn: false,
            answered: row.coordination?.response_type != null,
            admitted: admitted.contains(offerUsers[index].id),
          ),
      },
    );
  }
}
