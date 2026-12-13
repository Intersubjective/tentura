import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/coordination/derive_beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_input_builders.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';

/// Resolves gated primary CTA label for My Work authored cards.
String? myWorkPhasePrimaryCtaLabel({
  required L10n l10n,
  required MyWorkCardViewModel vm,
  required String viewerUserId,
}) => formatBeaconPhasePrimaryCtaLabel(
  l10n,
  myWorkEffectivePrimaryAction(vm: vm, viewerUserId: viewerUserId),
  isAuthor: vm.beacon.author.id == viewerUserId,
);

BeaconPhasePrimaryAction myWorkEffectivePrimaryAction({
  required MyWorkCardViewModel vm,
  required String viewerUserId,
}) {
  final input = beaconPhaseInputFromMyWorkCard(vm);
  final result = deriveBeaconCoordinationPhase(input);
  final isAuthor = vm.beacon.author.id == viewerUserId;
  final suggested = result.suggestedAction;
  final action =
      suggested == BeaconPhasePrimaryAction.none &&
          isAuthor &&
          vm.beacon.status.isOpenFamily &&
          (vm.beacon.admittedHelperCount > 0 ||
              vm.beacon.status == BeaconStatus.enoughHelp)
      ? BeaconPhasePrimaryAction.openRoom
      : suggested;
  return resolveEffectivePrimaryAction(
    suggested: action,
    isAuthor: isAuthor,
    isAuthorOrSteward: isAuthor,
    canCoordinateInRoom: true,
    isPersonallyResponsibleForBlocker: viewerIsPersonallyResponsibleForBlocker(
      openBlocker: vm.roomOpenBlocker,
      viewerUserId: viewerUserId,
    ),
    canOfferHelp: false,
    canNavigateRoom: true,
  );
}
