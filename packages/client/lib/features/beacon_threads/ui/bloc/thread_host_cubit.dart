import 'package:flutter/widgets.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/entity/room_composer_intent.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/ui/widget/chat_reading_anchor.dart';

import 'room_cubit.dart';
import 'thread_host_state.dart';

export 'package:flutter_bloc/flutter_bloc.dart';

typedef RoomCubitFactory =
    RoomCubit Function({
      required String beaconId,
      String? threadItemId,
      DateTime? initialUnreadAnchorAt,
      RoomCapabilities capabilities,
    });

/// Hosts the General discussion room only (plan §6.1).
class ThreadHostCubit extends Cubit<ThreadHostState> {
  ThreadHostCubit({
    required this._beaconId,
    this.capabilities = const RoomCapabilities.request(),
    RoomCubitFactory roomCubitFactory = RoomCubit.new,
  }) : _factory = roomCubitFactory,
       super(const ThreadHostState());

  final String _beaconId;
  final RoomCapabilities capabilities;
  final RoomCubitFactory _factory;

  RoomCubit? _roomCubit;

  /// Cached after the Request detail content load; never seeded from placeholder.
  BeaconStatus? _beaconStatus;
  bool _beaconExpired = false;
  String? _beaconAuthorId;
  Future<void> _switchTail = Future<void>.value();
  int _windowClassTransitionGeneration = 0;

  /// Keep the last General projection when the compact Chat lease closes.
  int _lastBatonAsks = 0;
  int get outstandingBatonAsks =>
      _roomCubit?.state.outstandingBatonAsks ?? _lastBatonAsks;

  RoomCubit? get roomCubit => _roomCubit;

  /// Where the reader left the General room. Kept while the compact Chat
  /// lease closes the room, so the next room body reopens at that message
  /// instead of the first unread or the latest one; null for that policy.
  ChatReadingAnchor? readingAnchor;

  String? _focusFactId;

  /// Focuses fact [factId] in the General room, now or once it exists.
  void focusFact(String? factId) {
    _focusFactId = factId;
    final room = _roomCubit;
    if (factId != null && room != null && !room.isClosed && !state.switching) {
      _focusFactId = null;
      room.focusFact(factId);
    }
  }

  /// Held until a General room cubit exists to take it.
  RoomComposerIntent? _pendingComposerIntent;

  /// Hands [intent] to the open General room, or to the next one created.
  void armComposerIntent(RoomComposerIntent intent) {
    final room = _roomCubit;
    if (room != null && !room.isClosed && !state.switching) {
      _pendingComposerIntent = null;
      room.armComposerIntent(intent);
      return;
    }
    _pendingComposerIntent = intent;
  }

  /// Push lifecycle status into the active room cubit (and cache for rebuilds).
  /// [expired]: a Post past its `expiresAt`, whatever its status.
  void syncBeaconStatus(
    BeaconStatus status, {
    String? authorId,
    bool expired = false,
  }) {
    final expiryChanged = expired != _beaconExpired;
    _beaconStatus = status;
    _beaconExpired = expired;
    if (authorId != null) _beaconAuthorId = authorId;
    final room = _roomCubit;
    if (room != null && !room.isClosed) {
      room.syncBeaconStatus(status, authorId: authorId);
      if (expiryChanged) room.syncBeaconExpired(expired);
    }
  }

  void _cancelWindowClassTransition() {
    _windowClassTransitionGeneration++;
  }

  void scheduleWindowClassTransition(void Function() action) {
    final generation = ++_windowClassTransitionGeneration;
    WidgetsBinding.instance.scheduleFrameCallback((_) {
      if (isClosed || generation != _windowClassTransitionGeneration) return;
      action();
    });
  }

  Future<void> ensureGeneral(RequestThread generalThread) async {
    if (!generalThread.isGeneral) return;
    if (state.openThreadId == RequestThread.generalId &&
        _roomCubit != null &&
        !state.switching) {
      return;
    }
    await select(generalThread);
  }

  Future<void> select(RequestThread thread) async {
    if (!thread.isGeneral) return;
    _cancelWindowClassTransition();
    final generation = state.selectionGeneration + 1;
    emit(state.copyWith(switching: true, selectionGeneration: generation));
    final operation = _switchTail.then((_) async {
      if (isClosed || generation != state.selectionGeneration) return;
      final old = _roomCubit;
      _lastBatonAsks = outstandingBatonAsks;
      _roomCubit = null;
      if (old != null && !old.isClosed) await old.close();
      if (isClosed || generation != state.selectionGeneration) return;
      _roomCubit = _factory(
        beaconId: _beaconId,
        threadItemId: null,
        initialUnreadAnchorAt: thread.lastSeenAt,
        capabilities: capabilities,
      );
      final cached = _beaconStatus;
      if (cached != null) {
        _roomCubit!.syncBeaconStatus(cached, authorId: _beaconAuthorId);
        if (_beaconExpired) _roomCubit!.syncBeaconExpired(true);
      }
      final intent = _pendingComposerIntent;
      if (intent != null) {
        _pendingComposerIntent = null;
        _roomCubit!.armComposerIntent(intent);
      }
      final focusFactId = _focusFactId;
      if (focusFactId != null) {
        _focusFactId = null;
        _roomCubit!.focusFact(focusFactId);
      }
      emit(
        state.copyWith(
          openThreadId: RequestThread.generalId,
          switching: false,
        ),
      );
    });
    _switchTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> clear() async {
    _cancelWindowClassTransition();
    final generation = state.selectionGeneration + 1;
    emit(state.copyWith(switching: true, selectionGeneration: generation));
    final operation = _switchTail.then((_) async {
      if (isClosed || generation != state.selectionGeneration) return;
      final old = _roomCubit;
      _lastBatonAsks = outstandingBatonAsks;
      _roomCubit = null;
      if (old != null && !old.isClosed) await old.close();
      if (isClosed || generation != state.selectionGeneration) return;
      emit(state.copyWith(openThreadId: null, switching: false));
    });
    _switchTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    final generation = state.selectionGeneration + 1;
    emit(state.copyWith(selectionGeneration: generation));
    await _switchTail;
    final owned = _roomCubit;
    _roomCubit = null;
    if (owned != null && !owned.isClosed) {
      await owned.close();
    }
    return super.close();
  }
}
