import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/profile_relationship_reconcile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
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
         ),
         _ => ProfileViewState(loadError: 'Wrong id: $id'),
       }) {
    if (state.loadError != null) {
      _effects.emit(ShowError(state.loadError!));
      return;
    }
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
         ),
         _ => ProfileViewState(loadError: 'Wrong id: $id'),
       }) {
    if (state.loadError != null) {
      _effects.emit(ShowError(state.loadError!));
      return;
    }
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
  bool _hasLoaded = false;
  Profile? _profileBeforeBlock;

  static const _refreshDebounce = Duration(milliseconds: 100);

  void _showSnackError(Object error) {
    _effects.emit(ShowError(error));
    if (!isClosed) {
      emit(state.copyWith(status: const StateIsSuccess()));
    }
  }

  @override
  Future<void> close() async {
    _refreshTimer?.cancel();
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
      emit(state.copyWith(status: StateStatus.isLoading));
    }
    try {
      final snapshot = await _case.load(_profileId);
      if (isClosed || sequence != _fetchSequence) return;
      emit(
        ProfileViewState(
          profile: snapshot.profile,
          cues: snapshot.cues,
          subjectiveTags: snapshot.subjectiveTags,
          sharedContexts: snapshot.sharedContexts,
        ),
      );
      _hasLoaded = true;
    } catch (e) {
      if (isClosed || sequence != _fetchSequence) return;
      if (!_hasLoaded) {
        final blockedProfile = await _blockedProfileForFetchFailure(e);
        if (isClosed || sequence != _fetchSequence) return;
        if (blockedProfile != null) {
          emit(
            ProfileViewState(
              profile: blockedProfile,
              blockedProfile: blockedProfile,
            ),
          );
          return;
        }
        emit(state.copyWith(loadError: e, status: const StateIsSuccess()));
      } else if (e is ProfileFetchException) {
        // Not a transient failure: the server answered and no longer returns
        // this profile (a block from either side or another session, or a
        // deleted account). Keeping the loaded profile would leave trust and
        // request actions the server now rejects (B056 review).
        final blockedProfile = await _blockedProfileForFetchFailure(e);
        if (isClosed || sequence != _fetchSequence) return;
        if (blockedProfile != null) {
          final current = state.profile;
          final blocked = Profile(
            id: _profileId,
            displayName: blockedProfile.displayName.isNotEmpty
                ? blockedProfile.displayName
                : current.displayName,
            image: blockedProfile.image ?? current.image,
          );
          emit(ProfileViewState(profile: blocked, blockedProfile: blocked));
          return;
        }
        // Same state as opening a profile the server does not return.
        _hasLoaded = false;
        emit(
          ProfileViewState(
            profile: Profile(id: _profileId),
            loadError: e,
            status: const StateIsSuccess(),
          ),
        );
      } else {
        emit(state.copyWith(status: const StateIsSuccess()));
      }
      if (showError) _effects.emit(ShowError(e));
    }
  }

  Future<Profile?> _blockedProfileForFetchFailure(Object error) async {
    if (error is! ProfileFetchException) return null;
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
      _profileBeforeBlock = state.profile;
      final current = state.profile;
      final blocked = Profile(
        id: _profileId,
        displayName: current.displayName.isNotEmpty
            ? current.displayName
            : event.value.blocked.displayName,
        image: current.image ?? event.value.blocked.image,
      );
      emit(ProfileViewState(profile: blocked, blockedProfile: blocked));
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
      emit(
        state.copyWith(
          blockedProfile: null,
          status: const StateIsSuccess(),
        ),
      );
      await fetch(showLoading: false, showError: false);
      if (isClosed) return;
      final reconciled = reconcileAfterUnblock(
        beforeBlock: beforeBlock,
        fetched: state.profile,
      );
      _profileBeforeBlock = null;
      if (!identical(reconciled, state.profile)) {
        emit(state.copyWith(profile: reconciled));
      }
      _scheduleSilentFetch();
    } catch (e) {
      _showSnackError(e);
    }
  }

  Future<void> addFriend() => _setRelationship(add: true);

  Future<void> removeFriend() => _setRelationship(add: false);

  Future<void> _setRelationship({required bool add}) async {
    final sequence = ++_fetchSequence;
    emit(state.copyWith(status: StateStatus.isLoading));
    try {
      final profile = add
          ? await _case.addFriend(state.profile)
          : await _case.removeFriend(state.profile);
      if (isClosed || sequence != _fetchSequence) return;
      emit(
        state.copyWith(
          profile: profile,
          status: StateStatus.isSuccess,
        ),
      );
    } catch (e) {
      _showSnackError(e);
    }
  }

  void updatePrivateLabels(List<String> slugs) {
    emit(
      state.copyWith(
        cues: state.cues.copyWith(privateLabels: slugs),
      ),
    );
  }

  void updateViewerVisible(List<CapabilityWithSource> viewerVisible) {
    emit(
      state.copyWith(cues: state.cues.copyWith(viewerVisible: viewerVisible)),
    );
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
