import 'dart:async';

import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/domain/exception.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/favorites/data/repository/favorites_remote_repository.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/post_view/data/repository/post_membership_repository.dart';
import 'package:tentura/features/post_view/data/repository/post_mute_repository.dart';
import 'package:tentura/features/post_view/domain/use_case/post_view_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/post_view/ui/message/post_messages.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

class PostViewState extends StateBase {
  const PostViewState({
    required this.beacon,
    this.summary,
    this.forwardedToMe,
    this.forwardEdges = const [],
    super.status = const StateIsLoading(),
  });

  final Beacon beacon;

  /// The viewer's conversation row for this Post (root excerpt, mute expiry).
  final PostSummary? summary;

  /// The forward that brought the Post to the viewer, if one did.
  final ForwardEdge? forwardedToMe;

  /// Every forward of the Post the viewer may see (who brought whom in).
  final List<ForwardEdge> forwardEdges;

  PostViewState copyWith({
    Beacon? beacon,
    PostSummary? summary,
    bool clearSummary = false,
    ForwardEdge? forwardedToMe,
    bool clearForwardedToMe = false,
    List<ForwardEdge>? forwardEdges,
    StateStatus? status,
  }) => PostViewState(
    beacon: beacon ?? this.beacon,
    summary: clearSummary ? null : summary ?? this.summary,
    forwardedToMe: clearForwardedToMe
        ? null
        : forwardedToMe ?? this.forwardedToMe,
    forwardEdges: forwardEdges ?? this.forwardEdges,
    status: status ?? this.status,
  );
}

/// The Post read returned no content. Keep the last known author for attribution.
final class PostViewUnavailable extends PostViewState {
  const PostViewUnavailable({required super.beacon})
    : super(status: const StateIsSuccess());

  String? get authorName {
    final name = beacon.author.shownName;
    return name.isEmpty ? null : name;
  }
}

/// Hosts a Post's room: loads the beacon itself and nothing Request-only.
class PostViewCubit extends Cubit<PostViewState> implements RoomHost {
  PostViewCubit({
    required String id,
    required this.myProfile,
    BeaconRepository? beaconRepository,
    this.postViewCase,
    UiEffectPort? effects,
    this.muteRepository,
    this.membershipRepository,
    this.favoritesRepository,
    DateTime Function()? clock,
  }) : _beaconRepository = beaconRepository ?? GetIt.I<BeaconRepository>(),
       _clock = clock ?? DateTime.now,
       _effects = effects ?? GetIt.I<UiEffectPort>(),
       super(PostViewState(beacon: _emptyBeacon.copyWith(id: id))) {
    _beaconChangesSub = _beaconRepository.changes.listen((event) {
      if (event.id == beaconId &&
          (event is RepositoryEventInvalidate<Beacon> ||
              event is RepositoryEventUpdate<Beacon>)) {
        unawaited(fetch());
      }
    });
    if (GetIt.I.isRegistered<RealtimeSyncCase>()) {
      final realtime = GetIt.I<RealtimeSyncCase>();
      _roomMessageChangesSub = realtime
          .changesForAggregate(
            kinds: const {RealtimeEntityKind.roomMessage},
            aggregateId: id,
          )
          .listen((_) => unawaited(_refreshSummary()));
      _catchUpsSub = realtime.catchUps.listen(
        (_) => unawaited(_refreshSummary()),
      );
    }
  }

  static final _emptyBeacon = Beacon(
    kind: BeaconKind.post,
    createdAt: DateTime.fromMillisecondsSinceEpoch(0),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );

  final Profile myProfile;

  final BeaconRepository _beaconRepository;
  late final StreamSubscription<RepositoryEvent<Beacon>> _beaconChangesSub;
  StreamSubscription<RealtimeEntityChange>? _roomMessageChangesSub;
  StreamSubscription<void>? _catchUpsSub;
  Future<void>? _summaryRefresh;
  bool _summaryRefreshQueued = false;

  /// Conversation row and inbound forward; built from DI on first use.
  PostViewCase? postViewCase;

  final UiEffectPort _effects;

  // Built from DI on first use, so a screen that never writes needs none.
  PostMuteRepository? muteRepository;
  PostMembershipRepository? membershipRepository;
  FavoritesRemoteRepository? favoritesRepository;

  final DateTime Function() _clock;

  @override
  String get beaconId => state.beacon.id;

  @override
  Profile get author => state.beacon.author;

  @override
  BeaconStatus get status => state.beacon.status;

  @override
  bool get isAdmissionBlocked => false;

  @override
  bool get coordinationDeniesAdmission => false;

  @override
  RoomCapabilities get capabilities => const RoomCapabilities.post();

  @override
  Stream<void> get changes => stream.map((_) {});

  @override
  Future<void> close() async {
    await _beaconChangesSub.cancel();
    await _roomMessageChangesSub?.cancel();
    await _catchUpsSub?.cancel();
    await super.close();
  }

  Future<void> fetch() async {
    try {
      final beacon = await _beaconRepository.fetchBeaconById(beaconId);
      if (isClosed) return;
      emit(state.copyWith(beacon: beacon, status: const StateIsSuccess()));
    } on BeaconFetchException {
      if (!isClosed) {
        emit(
          PostViewUnavailable(
            beacon: _emptyBeacon.copyWith(id: beaconId, author: author),
          ),
        );
      }
      return;
    } on Object catch (e) {
      if (isClosed) return;
      if (e is ConnectionUplinkException && !state.isSuccess) {
        // The offline entry screen owns retry; other failures keep the
        // existing error effect, including a stream that ends without data.
        emit(state.copyWith(status: StateHasError(e)));
        return;
      }
      _effects.emit(ShowError(e));
      if (state is! PostViewUnavailable && state.isLoading) {
        emit(state.copyWith(status: const StateIsSuccess()));
      }
      return;
    }
    await _fetchExtras();
  }

  /// Author-only and one-way: lets any member forward the Post.
  Future<void> allowForwarding() async {
    try {
      await _beaconRepository.openForwarding(beaconId);
    } on Object catch (e) {
      if (!isClosed) _effects.emit(ShowError(e));
      return;
    }
    await fetch();
  }

  /// The cubit's notion of now, so the screen and its tests share one clock.
  DateTime now() => _clock();

  /// Author-only: ends the Post [duration] from now (the server rejects an
  /// extension).
  Future<void> shorten(Duration duration) => _write(() async {
    await (membershipRepository ??= GetIt.I<PostMembershipRepository>())
        .postShorten(beaconId, expiresAt: _clock().add(duration));
    await fetch();
  });

  /// Author-only: closes the Post at once.
  Future<void> closeNow() => _write(() async {
    await (membershipRepository ??= GetIt.I<PostMembershipRepository>())
        .postClose(beaconId);
    await fetch();
  });

  /// Author-only: removes the Post and leaves its screen.
  Future<void> delete() async {
    try {
      await _beaconRepository.delete(beaconId);
    } on Object catch (e) {
      if (!isClosed) _effects.emit(ShowError(e));
      return;
    }
    _effects.emit(const NavigateBack());
  }

  /// Mutes the Post for [duration] from now; `null` mutes it for good.
  Future<void> mute([Duration? duration]) => _write(() async {
    await (muteRepository ??= GetIt.I<PostMuteRepository>()).setMute(
      beaconId: beaconId,
      mutedUntil: duration == null ? null : _clock().add(duration),
    );
    GetIt.I<ConstellationFieldStoreCase>().noteBeaconMuted(beaconId);
    await _fetchExtras();
  });

  Future<void> unmute() => _write(() async {
    await (muteRepository ??= GetIt.I<PostMuteRepository>()).clearMute(
      beaconId,
    );
    GetIt.I<ConstellationFieldStoreCase>().noteBeaconUnmuted(beaconId);
    await _fetchExtras();
  });

  /// Pins the Post among the viewer's conversations.
  Future<void> pin() => _write(() async {
    await (favoritesRepository ??= GetIt.I<FavoritesRemoteRepository>()).pin(
      state.beacon,
    );
    await _fetchExtras();
  });

  Future<void> unpin() => _write(() async {
    await (favoritesRepository ??= GetIt.I<FavoritesRemoteRepository>()).unpin(
      userId: myProfile.id,
      beacon: state.beacon,
    );
    await _fetchExtras();
  });

  /// Recipient-only: leaves the conversation and closes the screen; the
  /// snackbar's «Вернуть» brings the viewer back and reopens the Post.
  Future<void> leave() => _write(() async {
    final membership = membershipRepository ??=
        GetIt.I<PostMembershipRepository>();
    await membership.postLeave(beaconId);
    final id = beaconId;
    final effects = _effects;
    _effects.emit(const NavigateBack());
    _effects.emit(
      ShowMessage(
        PostLeftMessage(
          // Runs after this cubit is closed with its screen: it only uses
          // the repository and the app-wide effects port.
          onPressed: () => unawaited(() async {
            try {
              await membership.postReturn(id);
              effects.emit(NavigatePush('$kPathPostView/$id'));
            } on Object catch (e) {
              effects.emit(ShowError(e));
            }
          }()),
        ),
      ),
    );
  });

  Future<void> _write(Future<void> Function() action) async {
    try {
      await action();
    } on Object catch (e) {
      if (!isClosed) _effects.emit(ShowError(e));
    }
  }

  PostViewCase get _view => postViewCase ??= PostViewCase(
    GetIt.I<PostsRepositoryPort>(),
    GetIt.I<ForwardRepository>(),
  );

  /// Re-read the same total as the Posts list, even for message changes
  /// outside the loaded Chat page. Coalesce hints during an existing read.
  Future<void> _refreshSummary() async {
    if (isClosed || state is PostViewUnavailable) return;
    final pending = _summaryRefresh;
    if (pending != null) {
      _summaryRefreshQueued = true;
      return pending;
    }
    await (_summaryRefresh = _readSummaries());
  }

  Future<void> _readSummaries() async {
    try {
      do {
        _summaryRefreshQueued = false;
        await _readSummary();
      } while (_summaryRefreshQueued &&
          !isClosed &&
          state is! PostViewUnavailable);
    } finally {
      _summaryRefresh = null;
    }
  }

  Future<void> _readSummary() async {
    try {
      final summary = await _view.summaryOf(beaconId);
      if (isClosed || state is PostViewUnavailable) return;
      // A loaded «not in the conversation» clears a stale summary.
      emit(state.copyWith(summary: summary, clearSummary: summary == null));
    } on Object catch (_) {
      // A failed summary read leaves the room usable with its last summary.
    }
  }

  Future<void> _fetchExtras() async {
    await _refreshSummary();
    if (isClosed || state is PostViewUnavailable) return;
    try {
      final edges = await _view.forwardEdges(beaconId);
      if (isClosed || state is PostViewUnavailable) return;
      final inbound = state.beacon.author.id == myProfile.id
          ? state.forwardedToMe
          : PostViewCase.latestTo(edges, myProfile.id);
      emit(
        state.copyWith(
          forwardedToMe: inbound,
          clearForwardedToMe: inbound == null,
          forwardEdges: edges,
        ),
      );
    } on Object catch (_) {
      // Keep the last known forwards; they are decoration.
    }
  }
}
