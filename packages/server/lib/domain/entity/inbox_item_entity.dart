import 'package:freezed_annotation/freezed_annotation.dart';

import 'beacon_entity.dart';

part 'inbox_item_entity.freezed.dart';

@freezed
abstract class InboxItemEntity with _$InboxItemEntity {
  /// An item is a forwarded Request, a pending statement review or a return
  /// note, and only one of them.
  @Assert(
    '(beaconId == null ? 0 : 1) + (reviewRevisionId == null ? 0 : 1) '
    '+ (responseRevisionId == null ? 0 : 1) == 1',
  )
  const factory InboxItemEntity({
    required String userId,
    required DateTime latestForwardAt,
    String? beaconId,

    /// The revision a review item asks its subject to approve or decline.
    String? reviewRevisionId,

    /// The revision whose subject has answered its author with a note.
    String? responseRevisionId,
    @Default(0) int forwardCount,
    @Default('') String latestNotePreview,

    /// 0 = needs_me, 1 = watching, 2 = rejected
    @Default(0) int status,
    @Default('') String rejectionMessage,
    String? context,
    BeaconEntity? beacon,
  }) = _InboxItemEntity;

  const InboxItemEntity._();
}
