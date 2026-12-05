import 'package:freezed_annotation/freezed_annotation.dart';

part 'placeholder_forward.freezed.dart';

@freezed
sealed class PlaceholderForward with _$PlaceholderForward {
  const factory PlaceholderForward.pending({
    required String senderId,
    required String phantomId,
    required String displayName,
  }) = PendingPlaceholderForward;

  const factory PlaceholderForward.lapsed({
    required String senderId,
    required String phantomId,
    required String displayName,
    @Default(false) bool isAccount,
  }) = LapsedPlaceholderForward;

  const factory PlaceholderForward.offered({
    required String senderId,
    required String phantomId,
    required String displayName,
    ({String id, String mergeId})? confirmation,
  }) = OfferedPlaceholderForward;
}
