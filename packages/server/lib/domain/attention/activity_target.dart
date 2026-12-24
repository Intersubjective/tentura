import 'package:tentura_server/consts/beacon_activity_event_consts.dart';

/// What an Activity event leads to. Each kind is opened by one read of the
/// same viewer.
enum ActivityTargetKind {
  request,
  post,
  participant,
  plan,
  planStep,
  fact,

  /// The Discussion message that carries the Baton.
  baton,

  /// A plain Discussion message.
  message,
}

typedef ActivityTarget = ({
  ActivityTargetKind kind,
  String id,
  String requestId,
});

/// Where a receipt of [event] about [beaconId] leads, before the viewer's
/// access to that object is checked. A Post is still named as a Request.
ActivityTarget? receiptTarget({
  required String event,
  required String? beaconId,
  required String? entityId,
  required String? stepId,
}) {
  if (beaconId == null) return null;
  final (kind, id) = switch (event) {
    'helpOfferSubmitted' || 'participantJoined' => (
      ActivityTargetKind.participant,
      entityId,
    ),
    'planStepDue' ||
    'planStepTurn' ||
    'planStepReminder' ||
    'planStepOverdue' ||
    'planStepLate' ||
    'planCantMake' ||
    'planStepUnassigned' ||
    'planStepDone' => (ActivityTargetKind.planStep, stepId),
    'planChangePending' || 'planEdited' => (ActivityTargetKind.plan, beaconId),
    'batonAsked' ||
    'batonTaken' ||
    'batonAllAnswered' ||
    'batonPartnerAsked' ||
    'batonPartnerAnswered' => (ActivityTargetKind.baton, entityId),
    'roomMention' ||
    'roomMessagePosted' => (ActivityTargetKind.message, entityId),
    _ => (ActivityTargetKind.request, beaconId),
  };
  return id == null ? null : (kind: kind, id: id, requestId: beaconId);
}

/// Where an entry of the Request's activity log leads, before the viewer's
/// access to that object is checked.
ActivityTarget? activityLogTarget({
  required int type,
  required String beaconId,
  String? stepId,
  String? userId,
  String? factId,
}) {
  final (kind, id) = switch (type) {
    BeaconActivityEventTypeBits.factPinned ||
    BeaconActivityEventTypeBits.factVisibilityChanged ||
    BeaconActivityEventTypeBits.factEdited ||
    BeaconActivityEventTypeBits.factRemoved => (
      ActivityTargetKind.fact,
      factId,
    ),
    BeaconActivityEventTypeBits.planRevised ||
    BeaconActivityEventTypeBits.planCopied => (
      ActivityTargetKind.plan,
      beaconId,
    ),
    BeaconActivityEventTypeBits.planStepDone ||
    BeaconActivityEventTypeBits.planCantMake => (
      ActivityTargetKind.planStep,
      stepId,
    ),
    BeaconActivityEventTypeBits.participantJoined ||
    BeaconActivityEventTypeBits.participantLeft ||
    BeaconActivityEventTypeBits.participantRemoved => (
      ActivityTargetKind.participant,
      userId,
    ),
    _ => (ActivityTargetKind.request, beaconId),
  };
  return id == null ? null : (kind: kind, id: id, requestId: beaconId);
}
