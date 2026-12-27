import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';

part 'activity_quiet_forward.freezed.dart';

/// A Request or Post that reached the viewer by quiet forwards alone.
@freezed
abstract class ActivityQuietForward with _$ActivityQuietForward {
  const factory ActivityQuietForward({
    required String beaconId,
    required BeaconKind kind,

    /// When it first reached the viewer; later forwards do not move it.
    required DateTime listPositionAt,
    required List<QuietForwardSender> senders,

    /// Everybody who forwarded it, however many [senders] names.
    required int totalDistinctSenders,
  }) = _ActivityQuietForward;
}

typedef QuietForwardSender = ({String id, String displayName});

/// A server-ordered page of the viewer's Quiet list.
@freezed
abstract class ActivityQuietForwardPage with _$ActivityQuietForwardPage {
  const factory ActivityQuietForwardPage({
    @Default(<ActivityQuietForward>[]) List<ActivityQuietForward> items,
    @Default(0) int totalCount,
    String? nextCursor,
  }) = _ActivityQuietForwardPage;
}
