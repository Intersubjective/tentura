import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/settings/domain/use_case/quiet_forwards_case.dart';
import 'package:tentura/ui/bloc/reload_when_online.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../domain/entity/inbox_item.dart';
import '../../domain/entity/post_summary.dart';
import '../../domain/use_case/inbox_case.dart';
import '../../domain/use_case/posts_case.dart';
import 'activity_quiet_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'activity_quiet_state.dart';

typedef _Cards = ({
  Map<String, InboxItem> requests,
  Map<String, PostSummary> posts,
});

/// The group of quiet forwards at the end of Activity.
///
/// What belongs to it, in which order and how much there is, is the server's
/// answer; nothing here is worked out from the rest of Activity.
class ActivityQuietCubit extends Cubit<ActivityQuietState> {
  ActivityQuietCubit({required this._userId})
    : super(const ActivityQuietState()) {
    _subscriptions = [
      GetIt.I<RealtimeSyncCase>()
          .changesFor(const {
            RealtimeEntityKind.inboxItem,
            RealtimeEntityKind.notification,
            RealtimeEntityKind.beacon,
          })
          .listen((_) => unawaited(refresh())),
      _inboxCase.localMutations.listen((_) => unawaited(refresh())),
      _inboxCase.catchUps.listen((_) => unawaited(refresh())),
      _quietForwardsCase.changes.listen((_) => unawaited(refresh())),
    ];
    _reloadWhenOnline = ReloadWhenOnline(
      lastLoadFailed: () => _lastRefreshFailed,
      reload: () => unawaited(refresh()),
    );
    unawaited(refresh());
  }

  final String _userId;
  final _attentionCase = GetIt.I<AttentionCase>();
  final _inboxCase = GetIt.I<InboxCase>();
  final _postsCase = GetIt.I<PostsCase>();
  final _quietForwardsCase = GetIt.I<QuietForwardsCase>();
  late final List<StreamSubscription<void>> _subscriptions;
  late final ReloadWhenOnline _reloadWhenOnline;

  /// The reads under way. They follow one another, so that a page never joins
  /// a list it was not read for.
  Future<void>? _reading;
  var _refreshWanted = false;
  var _lastRefreshFailed = false;

  @override
  Future<void> close() async {
    await _reloadWhenOnline.close();
    await Future.wait([
      for (final subscription in _subscriptions) subscription.cancel(),
    ]);
    return super.close();
  }

  void toggle() => emit(state.copyWith(isExpanded: !state.isExpanded));

  void collapse() => emit(state.copyWith(isExpanded: false));

  /// Reads again as much of the list as is shown, and who is quiet now.
  Future<void> refresh() {
    _refreshWanted = true;
    return _reading ??= _read();
  }

  /// Reads the page after those shown.
  Future<void> loadMore() async {
    if (state.nextCursor == null || state.isLoadingMore) return;
    emit(state.copyWith(isLoadingMore: true));
    await (_reading ??= _read());
  }

  /// Ends every quiet of [senderId]. What came quietly stays in the group.
  Future<void> showAsUsual(String senderId) async {
    try {
      await _quietForwardsCase.showAsUsual(senderId: senderId);
    } on Object catch (error) {
      GetIt.I<UiEffectPort>().emit(ShowError(error));
      return;
    }
    if (!isClosed) await refresh();
  }

  /// Takes an item out of the group until the server has answered; the result
  /// puts it back where it was.
  void Function() takeOut(String beaconId) {
    final index = state.forwards.indexWhere((e) => e.beaconId == beaconId);
    if (index < 0) return () {};
    final forward = state.forwards[index];
    emit(
      state.copyWith(
        forwards: [...state.forwards]..removeAt(index),
        totalCount: state.totalCount - 1,
      ),
    );
    return () {
      if (isClosed || state.forwards.any((e) => e.beaconId == beaconId)) return;
      emit(
        state.copyWith(
          forwards: [...state.forwards]
            ..insert(index.clamp(0, state.forwards.length), forward),
          totalCount: state.totalCount + 1,
        ),
      );
    };
  }

  Future<void> _read() async {
    try {
      while (!isClosed && (_refreshWanted || state.isLoadingMore)) {
        if (_refreshWanted) {
          _refreshWanted = false;
          await _readShown();
        } else {
          await _readNext();
        }
      }
    } finally {
      _reading = null;
    }
  }

  Future<void> _readShown() async {
    try {
      final quieted = await _quietForwardsCase.quietedSenderIds();
      final forwards = <ActivityQuietForward>[];
      ActivityQuietForwardPage page;
      String? cursor;
      do {
        page = await _attentionCase.activityQuietForwards(cursor: cursor);
        forwards.addAll(page.items);
        cursor = page.nextCursor;
      } while (cursor != null && forwards.length < state.forwards.length);
      final cards = await _cardsOf(forwards);
      _lastRefreshFailed = false;
      if (isClosed) return;
      emit(
        state.copyWith(
          forwards: forwards,
          totalCount: page.totalCount,
          nextCursor: cursor,
          requests: cards.requests,
          posts: cards.posts,
          quietedSenderIds: quieted,
        ),
      );
    } on Object catch (error, stackTrace) {
      _lastRefreshFailed = true;
      // What is shown stays.
      if (!isClosed) addError(error, stackTrace);
    }
  }

  Future<void> _readNext() async {
    final cursor = state.nextCursor;
    try {
      if (cursor == null) return;
      final page = await _attentionCase.activityQuietForwards(cursor: cursor);
      final cards = await _cardsOf(page.items);
      if (isClosed) return;
      final shown = {for (final forward in state.forwards) forward.beaconId};
      emit(
        state.copyWith(
          forwards: [
            ...state.forwards,
            for (final forward in page.items)
              if (!shown.contains(forward.beaconId)) forward,
          ],
          totalCount: page.totalCount,
          nextCursor: page.nextCursor,
          requests: {...state.requests, ...cards.requests},
          posts: {...state.posts, ...cards.posts},
        ),
      );
    } on Object catch (error, stackTrace) {
      if (!isClosed) addError(error, stackTrace);
    } finally {
      if (!isClosed) emit(state.copyWith(isLoadingMore: false));
    }
  }

  Future<_Cards> _cardsOf(List<ActivityQuietForward> forwards) async {
    final requestIds = [
      for (final forward in forwards)
        if (forward.kind == BeaconKind.request) forward.beaconId,
    ];
    final postIds = {
      for (final forward in forwards)
        if (forward.kind == BeaconKind.post) forward.beaconId,
    };
    final requests = requestIds.isEmpty
        ? const <InboxItem>[]
        : await _inboxCase.fetchInboxItemsForBeacons(
            userId: _userId,
            beaconIds: requestIds,
          );
    final posts = postIds.isEmpty
        ? const <PostSummary>[]
        : await _postsCase.myPosts();
    return (
      requests: {for (final item in requests) item.beaconId: item},
      posts: {
        for (final post in posts)
          if (postIds.contains(post.id)) post.id: post,
      },
    );
  }
}
