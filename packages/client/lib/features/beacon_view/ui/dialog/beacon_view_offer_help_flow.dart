import 'package:flutter/widgets.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../bloc/beacon_view_cubit.dart';
import '../util/help_offer_types_wire.dart';
import 'help_offer_message_dialog.dart';

/// The same offer editor serves a first offer (including the forward nudge)
/// and edits to an existing offer.
Future<void> beaconViewRunOfferHelpDialog(
  BuildContext context,
  BeaconViewCubit cubit,
  L10n l10n, {
  bool edit = false,
}) async {
  if (!context.mounted) return;
  final state = cubit.state;
  final offer = edit ? state.myActiveHelpOffer : null;
  if (!state.beacon.canCommitAsViewer || (edit && offer == null)) return;
  await HelpOfferMessageDialog.show(
    context,
    title: edit
        ? l10n.beaconHeaderUpdateHelpOffer
        : state.beacon.status == BeaconStatus.enoughHelp
        ? l10n.dialogOfferHelpAnywayTitle
        : l10n.dialogOfferHelpTitle,
    hintText: l10n.hintOfferHelpMessage,
    initialText: offer?.message ?? '',
    showHelpTypeChips: true,
    initialHelpTypeSlugs: helpOfferStoredHelpTypeSlugs(offer?.helpType),
    automaticSlugs: state.beacon.needs,
    writeAvailability: cubit.stream
        .map((s) => s.beacon.canCommitAsViewer)
        .distinct(),
    onSubmit: (outcome) => cubit.offerHelp(
      message: outcome.message,
      helpTypes: edit
          ? normalizeOfferHelpTypesWire(outcome.helpTypesWire)
          : outcome.helpTypesWire,
    ),
  );
}
