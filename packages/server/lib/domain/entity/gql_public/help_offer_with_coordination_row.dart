import 'package:meta/meta.dart';

import 'user_public_record.dart';

/// One beacon help offer with optional author coordination fields (V2).
@immutable
class HelpOfferWithCoordinationRow {
  const HelpOfferWithCoordinationRow({
    required this.beaconId,
    required this.userId,
    required this.message,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.user,
    this.helpType,
    this.roleLabel,
    this.withdrawReason,
    this.responseType,
    this.responseUpdatedAt,
    this.responseAuthorUserId,
    this.roomAccess,
    this.admissionAction,
    this.lastDeclineReason,
    this.lastRemoveReason,
    this.stakeState = 0,
    this.offerKind = 0,
    this.isDirectAuthorForward = false,
    this.authorSeenAt,
    this.backupDecisionPending,
    this.editedAt,
  });

  final String beaconId;
  final String userId;
  final String message;
  final String? helpType;
  final String? roleLabel;
  final int status;
  final String? withdrawReason;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int? responseType;
  final DateTime? responseUpdatedAt;
  final String? responseAuthorUserId;

  /// `beacon_participants.room_access` for this help offerer, if any row exists.
  final int? roomAccess;
  final int? admissionAction;
  final String? lastDeclineReason;
  final String? lastRemoveReason;
  final int stakeState;
  final int offerKind;
  final bool isDirectAuthorForward;

  /// Latest author/steward People-surface watermark at or after [createdAt]
  /// (issue #178 D2/D5); null when not seen yet or hidden from the viewer (D6).
  final DateTime? authorSeenAt;

  /// Enough-help backup obligation status, visible only to the steward.
  final bool? backupDecisionPending;

  /// When the helper last edited the offer's text or help types (#361);
  /// null when never. Unlike [updatedAt], accept/admission writes leave it.
  final DateTime? editedAt;
  final UserPublicRecord user;

  HelpOfferWithCoordinationRow copyWith({
    int? admissionAction,
    String? lastDeclineReason,
    String? lastRemoveReason,
    int? stakeState,
    int? offerKind,
    bool? isDirectAuthorForward,
    bool clearAdmissionFields = false,
  }) => HelpOfferWithCoordinationRow(
    beaconId: beaconId,
    userId: userId,
    message: message,
    status: status,
    createdAt: createdAt,
    updatedAt: updatedAt,
    user: user,
    helpType: helpType,
    roleLabel: roleLabel,
    withdrawReason: withdrawReason,
    responseType: responseType,
    responseUpdatedAt: responseUpdatedAt,
    responseAuthorUserId: responseAuthorUserId,
    roomAccess: roomAccess,
    admissionAction: clearAdmissionFields
        ? null
        : admissionAction ?? this.admissionAction,
    lastDeclineReason: clearAdmissionFields
        ? null
        : lastDeclineReason ?? this.lastDeclineReason,
    lastRemoveReason: clearAdmissionFields
        ? null
        : lastRemoveReason ?? this.lastRemoveReason,
    stakeState: stakeState ?? this.stakeState,
    offerKind: offerKind ?? this.offerKind,
    isDirectAuthorForward: isDirectAuthorForward ?? this.isDirectAuthorForward,
    authorSeenAt: clearAdmissionFields ? null : authorSeenAt,
    backupDecisionPending: clearAdmissionFields ? null : backupDecisionPending,
    editedAt: editedAt,
  );
}
