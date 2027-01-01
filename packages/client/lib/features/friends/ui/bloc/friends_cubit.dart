import 'dart:async';
import 'package:injectable/injectable.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/friends/domain/entity/person_list_meta.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';

import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import 'friends_state.dart';

export 'friends_state.dart';

/// Global Cubit
@singleton
class FriendsCubit extends Cubit<FriendsState> {
  FriendsCubit(
    this._case,
    this._effects,
  ) : super(const FriendsState(friends: {})) {
    _authChanges = _case.accountChanges.listen(
      _onAuthChanged,
      cancelOnError: false,
    );
    _friendsChanges = _case.localFriendChanges.listen(
      _onFriendsChanged,
      cancelOnError: false,
    );
    _contactChanges = _case.contactChanges.listen(
      (_) => _onContactNamesChanged(),
      cancelOnError: false,
    );
    _projectionChanges = _case.projectionChanges.listen(
      (_) => _scheduleSilentFetch(),
      cancelOnError: false,
    );
    _blockChanges = _case.blockChanges.listen(
      _onBlockChanged,
      cancelOnError: false,
    );
  }

  final FriendsCase _case;

  final UiEffectPort _effects;

  late final StreamSubscription<String> _authChanges;

  late final StreamSubscription<Profile> _friendsChanges;

  late final StreamSubscription<void> _contactChanges;
  late final StreamSubscription<void> _projectionChanges;
  late final StreamSubscription<RepositoryEvent<BlockIntent>> _blockChanges;

  static const _refreshDebounce = Duration(milliseconds: 100);
  Timer? _refreshTimer;
  int _fetchSequence = 0;

  @override
  @disposeMethod
  Future<void> close() async {
    _refreshTimer?.cancel();
    _case.unwatchPresence();
    await _authChanges.cancel();
    await _friendsChanges.cancel();
    await _contactChanges.cancel();
    await _projectionChanges.cancel();
    await _blockChanges.cancel();
    return super.close();
  }

  Future<void> fetch({
    bool showLoading = true,
    bool showError = true,
  }) async {
    final sequence = ++_fetchSequence;
    if (showLoading) {
      emit(state.copyWith(status: StateStatus.isLoading));
    }
    try {
      final snapshot = await _case.load();
      if (isClosed || sequence != _fetchSequence) return;
      emit(
        FriendsState(
          friends: snapshot.friends,
          friendContexts: snapshot.friendContexts,
          listMeta: snapshot.listMeta,
          firstLoadDone: true,
        ),
      );
      _case.watchPresence(snapshot.friends.keys.toSet());
    } catch (e) {
      if (isClosed || sequence != _fetchSequence) return;
      if (!state.firstLoadDone) {
        emit(state.copyWith(loadError: e, status: const StateIsSuccess()));
      } else if (showError) {
        _effects.emit(ShowError(e, onRetry: () => unawaited(fetch())));
        emit(state.copyWith(loadError: null, status: const StateIsSuccess()));
      }
    }
  }

  Future<void> addFriend(Profile user) => _case.addFriend(user);

  Future<void> removeFriend(Profile user, {bool confirmTrustLoss = false}) =>
      _case.removeFriend(user, confirmTrustLoss: confirmTrustLoss);

  Future<void> acceptInvitation(String id) => _case.acceptInvitation(id);

  void _onAuthChanged(String userId) {
    _refreshTimer?.cancel();
    _case.unwatchPresence();
    _fetchSequence++;
    emit(const FriendsState(friends: {}));
    if (userId.isNotEmpty) {
      unawaited(fetch());
    }
  }

  void _onFriendsChanged(Profile profile) {
    final next = {...state.friends};
    var optimistic = state.optimisticListMeta;
    if (profile.isFriend) {
      next[profile.id] = _case.applyContactOverlay(profile);
      final now = DateTime.now().toUtc();
      optimistic = {
        ...optimistic,
        profile.id: PersonListMeta(
          id: profile.id,
          newSince: now,
          newReason: profile.isMutualFriend
              ? PersonNewReason.mutual
              : PersonNewReason.trusted,
        ),
      };
    } else {
      next.remove(profile.id);
      if (optimistic.containsKey(profile.id)) {
        optimistic = {...optimistic}..remove(profile.id);
      }
    }
    emit(state.copyWith(friends: next, optimisticListMeta: optimistic));
    _scheduleSilentFetch();
  }

  /// A blocked person leaves the list at once. Every block starts a new
  /// fetch sequence, also when the person is not listed yet (the first load
  /// may still be in flight), so a load that started before the block cannot
  /// put them back; the refetch that follows has the server's answer.
  void _onBlockChanged(RepositoryEvent<BlockIntent> event) {
    if (isClosed) return;
    if (event is RepositoryEventCreate<BlockIntent>) {
      _fetchSequence++;
      if (state.friends.containsKey(event.id)) {
        emit(state.copyWith(friends: {...state.friends}..remove(event.id)));
      }
    }
    _scheduleSilentFetch();
  }

  void _onContactNamesChanged() {
    if (state.friends.isEmpty || isClosed) {
      return;
    }
    final next = {
      for (final e in state.friends.entries)
        e.key: _case.applyContactOverlay(e.value),
    };
    emit(state.copyWith(friends: next));
  }

  void _scheduleSilentFetch() {
    if (isClosed) return;
    _refreshTimer?.cancel();
    _refreshTimer = Timer(_refreshDebounce, () {
      _refreshTimer = null;
      if (!isClosed) {
        unawaited(fetch(showLoading: false, showError: false));
      }
    });
  }
}
