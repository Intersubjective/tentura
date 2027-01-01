import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/profile_relationship_reconcile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/exception/trust_removal.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/profile/domain/exception.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../domain/use_case/profile_view_case.dart';

import 'profile_view_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

export 'profile_view_state.dart';

class ProfileViewCubit extends Cubit<ProfileViewState> {
  ProfileViewCubit({
    required String id,
    ProfileViewCase? profileViewCase,
    BlockCase? blockCase,
    UiEffectPort? effects,
  }) : _profileId = id,
       _case = profileViewCase ?? GetIt.I<ProfileViewCase>(),
       _blockCase = blockCase ?? GetIt.I<BlockCase>(),
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       super(switch (id) {
         _ when id.startsWith('U') => ProfileViewState(
           profile: Profile(id: id),
           isPlaceholder: true,
         ),
         _ => ProfileViewState(loadError: 'Wrong id: $id'),
       }) {
    if (state.loadError != null) return;
    _projectionSub = _case
        .projectionChanges(id)
        .listen(
          (_) => _scheduleSilentFetch(),
          cancelOnError: false,
        );
    _blockChangesSub = _blockCase.changes
        .where((event) => event.id == id)
        .listen(_onBlockChanged, cancelOnError: false);
    unawaited(fetch());
  }

  @visibleForTesting
  ProfileViewCubit.test({
    required String id,
    required ProfileViewCase profileViewCase,
    required BlockCase blockCase,
    required UiEffectPort effects,
    bool autoFetch = true,
  }) : _profileId = id,
       _case = profileViewCase,
       _blockCase = blockCase,
       _effects = effects,
       super(switch (id) {
         _ when id.startsWith('U') => ProfileViewState(
           profile: Profile(id: id),
           isPlaceholder: true,
         ),
         _ => ProfileViewState(loadError: 'Wrong id: $id'),
       }) {
    if (state.loadError != null) return;
    if (autoFetch) {
      unawaited(fetch());
    }
  }

  final String _profileId;
  final ProfileViewCase _case;
  final BlockCase _blockCase;
  final UiEffectPort _effects;
  StreamSubscription<void>? _projectionSub;
  StreamSubscription<RepositoryEvent<BlockIntent>>? _blockChangesSub;
  Timer? _refreshTimer;
  int _fetchSequence = 0;
  Profile? _profileBeforeBlock;
  ({Profile before, bool restoresVouch, Timer expiry})? _pendingRelationship;

  static const _refreshDebounce = Duration(milliseconds: 100);
  static const _relationshipProjectionWindow = Duration(seconds: 10);

  void _showSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  @override
  Future<void> close() async {
    _refreshTimer?.cancel();
    _clearPendingRelationship();
    await _projectionSub?.cancel();
    await _blockChangesSub?.cancel();
    return super.close();
  }

  Future<void> fetch({
    bool showLoading = true,
    bool showError = true,
  }) async {
    final sequence = ++_fetchSequence;
    if (showLoading) {
      emit(state.copyWith(status: StateStatus.isLoading, loadError: null));
    }
    try {
      final snapshot = await _case.load(_profileId);
      if (isClosed || sequence != _fetchSequence) return;
      final profile = _reconcileRelationship(snapshot.profile);
      emit(
        ProfileViewState(
          trustWritePending: state.trustWritePending,
          preferLiveTrust:
              state.preferLiveTrust ||
              !identical(profile, snapshot.profile) ||
              (state.hasLoadedIdentity &&
                  (state.profile.viewerExplicitlyTrustsSubject !=
                          profile.viewerExplicitlyTrustsSubject ||
                      state.profile.subjectExplicitlyTrustsViewer !=
                          profile.subjectExplicitlyTrustsViewer)),
          profile: profile,
          sharedContexts: snapshot.sharedContexts,
        ),
      );
    } catch (e) {
      if (isClosed || sequence != _fetchSequence) return;
      if (e is ProfileFetchException) {
        final blocked = await _blockedProfileForFetchFailure();
        if (isClosed || sequence != _fetchSequence) return;
        if (blocked != null) {
          final previous = state.profile;
          final fallback = blocked.copyWith(
            displayName: blocked.displayName.isEmpty
                ? previous.displayName
                : blocked.displayName,
            image: blocked.image ?? previous.image,
          );
          emit(
            ProfileViewState(
              trustWritePending: state.trustWritePending,
              profile: fallback,
              blockedProfile: fallback,
              isPlaceholder: true,
            ),
          );
        } else {
          // A definitive miss invalidates any previously loaded identity.
          _clearPendingRelationship();
          emit(
            ProfileViewState(
              trustWritePending: state.trustWritePending,
              profile: Profile(id: _profileId),
              isPlaceholder: true,
              loadError: e,
            ),
          );
        }
      } else if (state.hasLoadedIdentity || state.isBlockedFallback) {
        emit(state.copyWith(status: const StateIsSuccess()));
        if (showError) _effects.emit(ShowError(e));
      } else {
        // The screen owns first-load failures, including the retry action.
        emit(state.copyWith(loadError: e, status: const StateIsSuccess()));
      }
    }
  }

  Profile _reconcileRelationship(Profile fetched) {
    final pending = _pendingRelationship;
    if (pending == null) return fetched;
    final (:before, :restoresVouch, expiry: _) = pending;
    if (restoresVouch) {
      final restored = reconcileAfterUnblock(
        beforeBlock: before,
        fetched: fetched,
      );
      if (!identical(restored, fetched)) return restored;
    } else if (!fetched.viewerExplicitlyTrustsSubject &&
        fetched.forwardMeritRankPositive &&
        fetched.score == before.score) {
      // The vote comes from the write table, not MeritRank: a positive vote
      // means the viewer vouched again elsewhere. Only the score can lag.
      return reconcileAfterViewerTrustWrite(
        before: before,
        fetched: fetched,
        myVote: 0,
      );
    }
    _clearPendingRelationship();
    return fetched;
  }

  void _trackRelationship(Profile before, {required bool restoresVouch}) {
    _clearPendingRelationship();
    // The profile response has no projection revision. An unchanged score or
    // a missing restored vouch cannot justify overriding the server forever.
    final expiry = Timer(_relationshipProjectionWindow, () {
      _pendingRelationship = null;
      if (!state.trustWritePending) {
        unawaited(fetch(showLoading: false, showError: false));
      }
    });
    _pendingRelationship = (
      before: before,
      restoresVouch: restoresVouch,
      expiry: expiry,
    );
  }

  void _clearPendingRelationship() {
    _pendingRelationship?.expiry.cancel();
    _pendingRelationship = null;
  }

  Future<Profile?> _blockedProfileForFetchFailure() async {
    try {
      final blocks = await _blockCase.fetchMyBlocks();
      for (final intent in blocks) {
        if (intent.blocked.id == _profileId) {
          return intent.blocked;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Blocking this person (from this screen or elsewhere) switches to the
  /// blocked state at once (B056). A silent refetch is not enough: the server
  /// now hides the profile, and a failed refetch after the first load keeps
  /// the old state, so trust and request actions stayed on screen.
  void _onBlockChanged(RepositoryEvent<BlockIntent> event) {
    if (isClosed) return;
    if (event is RepositoryEventCreate<BlockIntent>) {
      _refreshTimer?.cancel();
      _fetchSequence++;
      _clearPendingRelationship();
      _profileBeforeBlock = state.profile;
      final current = state.profile;
      final blocked = Profile(
        id: _profileId,
        displayName: current.displayName.isNotEmpty
            ? current.displayName
            : event.value.blocked.displayName,
        image: current.image ?? event.value.blocked.image,
      );
      emit(
        ProfileViewState(
          trustWritePending: state.trustWritePending,
          profile: blocked,
          blockedProfile: blocked,
          isPlaceholder: true,
        ),
      );
      return;
    }
    _scheduleSilentFetch();
  }

  Future<void> unblockBlockedProfile() async {
    final blocked = state.blockedProfile;
    if (blocked == null) return;
    final beforeBlock = _profileBeforeBlock;
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      await _blockCase.unblock(objectId: blocked.id);
      if (isClosed) return;
      if (beforeBlock != null && beforeBlock.viewerExplicitlyTrustsSubject) {
        _trackRelationship(beforeBlock, restoresVouch: true);
      }
      _profileBeforeBlock = null;
      emit(
        state.copyWith(
          blockedProfile: null,
          status: const StateIsSuccess(),
        ),
      );
      await fetch(showLoading: false, showError: false);
      if (isClosed) return;
      _scheduleSilentFetch();
    } catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> addFriend() => _setRelationship(add: true);

  Future<void> removeFriend({bool confirmTrustLoss = false}) =>
      _setRelationship(add: false, confirmTrustLoss: confirmTrustLoss);

  Future<void> _setRelationship({
    required bool add,
    bool confirmTrustLoss = false,
  }) async {
    if (state.trustWritePending) return;
    final sequence = ++_fetchSequence;
    emit(
      state.copyWith(trustWritePending: true, status: StateStatus.isSuccess),
    );
    try {
      final before = state.profile;
      final profile = add
          ? await _case.addFriend(before)
          : await _case.removeFriend(
              before,
              confirmTrustLoss: confirmTrustLoss,
            );
      if (isClosed || sequence != _fetchSequence) return;
      if (!add && before.viewerExplicitlyTrustsSubject) {
        _trackRelationship(before, restoresVouch: false);
      } else {
        _clearPendingRelationship();
      }
      // Connection facts are fetched separately and can lag this write.
      emit(state.copyWith(profile: profile, preferLiveTrust: true));
    } catch (e) {
      if (!add && TrustRemovalWarning.from(e) != null) rethrow;
      if (!isClosed) _effects.emit(ShowError(e));
    } finally {
      if (!isClosed) emit(state.copyWith(trustWritePending: false));
    }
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
