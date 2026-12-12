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
  });

  final BeaconPhaseStatusPresentation phaseStatus;
  final bool timeSlotOverdue;

  bool get isEmpty => phaseStatus.statusLine.trim().isEmpty;

  String get slot1 => phaseStatus.slot1;
  String get slot2 => phaseStatus.slot2 ?? '';
  TenturaTone get tone => phaseStatus.slot1Tone;
}

/// Header STATUS with optional room subtitle merged into slot2.
BeaconPhaseStatusPresentation myWorkHeaderPhaseStatus(
  MyWorkStatusLineData data, {
  String? roomSubtitle,
}) {
  var s2 = data.slot2.trim();
  final room = roomSubtitle?.trim() ?? '';
  if (room.isNotEmpty) {
    s2 = s2.isEmpty ? room : '$s2 · $room';
  }
  if (s2.isEmpty) return data.phaseStatus;
  return BeaconPhaseStatusPresentation(
    slot1: data.phaseStatus.slot1,
    slot2: s2,
    slot1Tone: data.phaseStatus.slot1Tone,
    slot2Tone: data.phaseStatus.slot2Tone,
  );
}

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
  );
}
