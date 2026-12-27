import 'package:tentura/domain/attention/entity/activity_quiet_forward.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/entity/inbox_item.dart';
import '../../domain/entity/post_summary.dart';

export 'package:tentura/domain/attention/entity/activity_quiet_forward.dart';
export 'package:tentura/ui/bloc/state_base.dart';

part 'activity_quiet_state.freezed.dart';

@freezed
abstract class ActivityQuietState extends StateBase with _$ActivityQuietState {
  const factory ActivityQuietState({
    /// The part of the Quiet list read so far, in the server's order.
    @Default(<ActivityQuietForward>[]) List<ActivityQuietForward> forwards,

    /// How many items the whole list has.
    @Default(0) int totalCount,

    /// Where the rest of the list begins; null when all of it is read.
    String? nextCursor,
    @Default(false) bool isLoadingMore,

    /// What the cards of [forwards] show, by beacon.
    @Default(<String, InboxItem>{}) Map<String, InboxItem> requests,
    @Default(<String, PostSummary>{}) Map<String, PostSummary> posts,

    /// Everybody whose forwards are quiet now, whether or not they are among
    /// the [senders].
    @Default(<String>{}) Set<String> quietedSenderIds,
    @Default(false) bool isExpanded,
    @Default(StateIsSuccess()) StateStatus status,
  }) = _ActivityQuietState;

  const ActivityQuietState._();

  /// Who the [forwards] came from: each person once, in the server's order.
  List<QuietForwardSender> get senders => {
    for (final forward in forwards)
      for (final sender in forward.senders) sender.id: sender,
  }.values.toList();
}
