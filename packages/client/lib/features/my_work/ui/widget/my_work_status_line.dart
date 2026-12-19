import 'package:clock/clock.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/coordination/derive_beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_input_builders.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';

/// Phase STATUS + optional room subtitle for My Work card headers.
final class MyWorkStatusLineData {
  const MyWorkStatusLineData({
    required this.phaseStatus,
    required this.timeSlotOverdue,
    this.slot2Kind = BeaconPhaseSlot2Kind.none,
  });

  final BeaconPhaseStatusPresentation phaseStatus;
  final bool timeSlotOverdue;

  /// What [slot2] says, so the header can place it.
  final BeaconPhaseSlot2Kind slot2Kind;

  bool get isEmpty => phaseStatus.statusLine.trim().isEmpty;

  String get slot1 => phaseStatus.slot1;
  String get slot2 => phaseStatus.slot2 ?? '';
  TenturaTone get tone => phaseStatus.slot1Tone;
}

/// Requests card header: the short lifecycle (slot1 alone) above the title,
/// and the context line under it — slot2 and the room subtitle.
///
/// The inactivity span is dropped when [hasPreview]: the preview line already
/// carries the age of that activity. A review countdown stays with its phase
/// («Final check · 2h 0m»): alone under the title it would mean nothing.
({BeaconPhaseStatusPresentation lifecycle, String context}) myWorkHeaderStatus(
  L10n l10n,
  MyWorkStatusLineData data, {
  String? roomSubtitle,
  bool hasPreview = false,
}) {
  final withPhase = data.slot2Kind == BeaconPhaseSlot2Kind.reviewCountdown;
  final slot2 = switch (data.slot2Kind) {
    BeaconPhaseSlot2Kind.noOffersYet => l10n.myWorkNoOffersYet,
    BeaconPhaseSlot2Kind.freshness when hasPreview => '',
    _ when withPhase => '',
    _ => _sentenceCase(data.slot2.trim()),
  };
  final room = roomSubtitle?.trim() ?? '';
  return (
    lifecycle: withPhase
        ? data.phaseStatus
        : BeaconPhaseStatusPresentation(
            slot1: data.phaseStatus.slot1,
            slot1Tone: data.phaseStatus.slot1Tone,
          ),
    context: [
      if (slot2.isNotEmpty) slot2,
      if (room.isNotEmpty) room,
    ].join(' · '),
  );
}

/// Slot2 fragments are written to follow «·» («нет активности 3 дня»); on
/// their own line they start with a capital.
String _sentenceCase(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

/// Derives shared phase status for My Work card headers.
MyWorkStatusLineData myWorkStatusLine({
  required L10n l10n,
  required MyWorkCardViewModel vm,
  DateTime? now,
  bool showActiveToday = true,
}) {
  final at = now ?? clock.now();
  final display = vm.displayStatus;
  final phase =
      vm.beacon.status == BeaconStatus.reviewOpen &&
          display != null &&
          display.status == BeaconStatus.reviewOpen &&
          display.slot2Kind == BeaconPhaseSlot2Kind.reviewCountdown
      ? display.toPhaseResult()
      : deriveBeaconCoordinationPhase(
          beaconPhaseInputFromMyWorkCard(vm, now: at),
        );
  final pres = formatBeaconPhaseStatus(
    l10n,
    phase,
    now: at,
    showActiveToday: showActiveToday,
  );

  return MyWorkStatusLineData(
    phaseStatus: pres,
    timeSlotOverdue: false,
    slot2Kind: phase.slot2Kind,
  );
}
