import 'package:freezed_annotation/freezed_annotation.dart';

import 'beacon_entity.dart';

part 'inbox_item_entity.freezed.dart';

@freezed
abstract class InboxItemEntity with _$InboxItemEntity {
  /// An item is either a forwarded Request or a pending statement review.
  @Assert('(beaconId == null) != (reviewRevisionId == null)')
  const factory InboxItemEntity({
    required String userId,
    required DateTime latestForwardAt,
    String? beaconId,

    /// The revision a review item asks its subject to approve or decline.
    String? reviewRevisionId,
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
