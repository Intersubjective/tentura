import 'dart:async';
import 'dart:collection';

import 'package:tentura/domain/entity/quoted_fact.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/exception/generic_exception.dart';

import '../entity/committed_mention.dart';

/// The submitted payload, separate from the live draft and any later reply.
final class RoomSend {
  RoomSend({
    required this.key,
    required this.message,
    required this.submittedBody,
    required List<RoomPendingUpload> uploads,
    required List<CommittedMention> mentions,
    required this.replyTarget,
    required this.quotedFact,
  }) : uploads = List.unmodifiable(uploads),
       mentions = List.unmodifiable(mentions);

  final String key;
  final RoomMessage message;

  /// Original body for the wire and draft restoration. The optimistic message
  /// is trimmed, like the server message and its mention ranges.
  final String submittedBody;
  final List<RoomPendingUpload> uploads;
  final List<CommittedMention> mentions;
  final RoomMessage? replyTarget;
  final QuotedFact? quotedFact;

  bool hasSameContent(RoomSend other) =>
      message.body == other.message.body &&
      message.replyToMessageId == other.message.replyToMessageId &&
      quotedFact?.factCardId == other.quotedFact?.factCardId &&
      quotedFact?.seq == other.quotedFact?.seq &&
      _sameList(mentions, other.mentions) &&
      _sameList(uploads, other.uploads);

  static bool _sameList<T>(List<T> a, List<T> b) =>
      a.length == b.length &&
      Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
}

// A transport failure can occur while the device is online.
enum RoomSendFailure { transport, unconfirmed, readOnly, attachments, rejected }

typedef FailedRoomSend = ({RoomSend send, RoomSendFailure reason});

final class RoomOutboxView {
  const RoomOutboxView({
    required this.uploading,
    required this.cancelKey,
    required this.failures,
    required this.restore,
    required this.refusedReadOnly,
    this.isOffline = false,
  });

  final bool uploading;
  final String? cancelKey;
  final List<FailedRoomSend> failures;
  final RoomSend? restore;
  final bool refusedReadOnly;
  final bool isOffline;

  bool isOfflineFailure(RoomSendFailure? reason) =>
      isOffline && reason == RoomSendFailure.transport;
}

/// Per-attempt context, carried through the existing createMessage pipeline.
/// The write and its extra uploads share a lifetime without exposing an HTTP
/// client or a mutable cancellation token in the message or upload entities.
final class RoomSendAttempt {
  RoomSendAttempt(this._onCommit, this._stillCurrent, this._messageId);

  static final _zoneKey = Object();
  static RoomSendAttempt? get current => switch (Zone.current[_zoneKey]) {
    final RoomSendAttempt attempt => attempt,
    _ => null,
  };

  final void Function() _onCommit;
  final bool Function() _stillCurrent;
  final _abort = Completer<void>();
  String? _messageId;

  Future<void> get abortTrigger => _abort.future;
  bool get cancelled => _abort.isCompleted;
  String? get messageId => _messageId;

  void checkCurrent() {
    if (cancelled || !_stillCurrent()) throw const _AbandonedRoomSend();
  }

  void confirmCommit(String messageId) {
    if (_messageId != null) return;
    _messageId = messageId;
    _onCommit();
  }

  void _cancel() {
    if (!cancelled) _abort.complete();
  }

  Future<String?> _run(Future<String?> Function() send) =>
      runZoned(send, zoneValues: {_zoneKey: this});
}

final class _AbandonedRoomSend implements Exception {
  const _AbandonedRoomSend();
}

final class _Entry {
  _Entry(this.send);
  final RoomSend send;
  bool retriedOnReconnect = false;
  RoomSendFailure? failure;
  String? messageId;
}

typedef _DispatchSend = Future<String?> Function(RoomSend send, bool isRetry);

/// Owns the outboxes for the current account, not for individual routes.
final class RoomSendOutbox {
  RoomSendOutbox(this._dispatch);

  final _DispatchSend _dispatch;
  final _rooms = <(String, String?), RoomOutbox>{};
  final _views = <(Object, RoomOutbox)>[];
  String _account = '';
  Object? _accountSource;
  StreamSubscription<String>? _accountSub;

  void watchAccount(
    Object source,
    String account,
    Stream<String> Function() changes, {
    required void Function() clearDrafts,
  }) {
    if (!identical(_accountSource, source)) {
      unawaited(_accountSub?.cancel());
      _accountSource = source;
      _accountSub = changes().listen(
        (account) => _useAccount(account, clearDrafts),
      );
    }
    _useAccount(account, clearDrafts);
  }

  void _useAccount(String account, void Function() clearDrafts) {
    if (_account == account) return;
    final previous = _account;
    _account = account;
    if (previous.isEmpty) {
      // Rooms mounted before the profile arrives have no sends to discard.
      for (final room in _rooms.values) {
        room
          .._accountId = account
          .._publish();
      }
      return;
    }
    clearDrafts();
    final stale = _rooms.values.toList();
    _rooms.clear();
    _views.clear();
    for (final room in stale) {
      room._abandon();
    }
  }

  RoomOutbox attach(Object view, String beaconId, String? threadItemId) {
    final room = _rooms.putIfAbsent((
      beaconId,
      threadItemId,
    ), () => RoomOutbox._(_dispatch, _account));
    _views.add((view, room));
    return room;
  }

  void detach(Object view) =>
      _views.removeWhere((item) => identical(item.$1, view));

  void retryOffline(Object view) {
    if (_views.lastOrNull case (
      final current,
      final room,
    ) when identical(current, view)) {
      room._retryOffline();
    }
  }
}

/// One writer per room. A route can subscribe, unsubscribe, or reopen without
/// owning a request or holding a continuation on a closed Cubit.
final class RoomOutbox {
  RoomOutbox._(this._dispatch, this._accountId);

  final _DispatchSend _dispatch;
  final _changes = StreamController<RoomOutboxUpdate>.broadcast(sync: true);
  final _queue = Queue<(_Entry, bool, Completer<bool>)>();
  final _failed = <String, _Entry>{};
  final _confirmed = <String, ({RoomMessage message, bool observed})>{};
  ({_Entry entry, RoomSendAttempt attempt})? _active;
  bool _draining = false;
  bool _abandoned = false;
  bool _refusedReadOnly = false;
  final _restorations = Queue<RoomSend>();

  String _accountId;
  String get accountId => _accountId;
  bool acceptsSendsFrom(String account) =>
      !_abandoned && account.isNotEmpty && account == _accountId;

  Stream<RoomOutboxUpdate> get changes => _changes.stream;
  Iterable<RoomMessage> get confirmed =>
      _confirmed.values.map((row) => row.message);
  Iterable<RoomMessage> get optimistic sync* {
    if (_active case (
      :final entry,
      :final attempt,
    ) when !attempt.cancelled && entry.messageId == null) {
      yield entry.send.message;
    }
    for (final (entry, _, _) in _queue) {
      if (entry.messageId == null) yield entry.send.message;
    }
  }

  RoomOutboxView view({bool isOffline = false}) {
    final active = _active;
    final uploading =
        active != null &&
        !active.attempt.cancelled &&
        active.entry.send.uploads.isNotEmpty;
    return RoomOutboxView(
      uploading: uploading,
      cancelKey: uploading && active.attempt.messageId == null
          ? active.entry.send.key
          : null,
      failures: List.unmodifiable([
        for (final entry in _failed.values)
          if (entry.failure case final reason?)
            (send: entry.send, reason: reason),
      ]),
      restore: _restorations.firstOrNull,
      refusedReadOnly: _refusedReadOnly,
      isOffline: isOffline,
    );
  }

  Future<bool> submit(RoomSend send) {
    for (final entry in _failed.values) {
      if (entry.send.hasSameContent(send)) return _retry(entry);
    }
    return _enqueue(_Entry(send), isRetry: false);
  }

  Future<bool> retry(String key) {
    final entry = _failed[key];
    return entry == null ? Future.value(false) : _retry(entry);
  }

  void _retryOffline() {
    for (final entry in _failed.values.toList()) {
      if (entry.failure != RoomSendFailure.transport ||
          entry.retriedOnReconnect) {
        continue;
      }
      entry.retriedOnReconnect = true;
      unawaited(_retry(entry));
    }
  }

  Future<bool> _retry(_Entry entry) {
    _failed.remove(entry.send.key);
    _restorations.removeWhere((send) => send.key == entry.send.key);
    return _enqueue(entry, isRetry: true);
  }

  Future<bool> _enqueue(_Entry entry, {required bool isRetry}) {
    if (_abandoned) return Future.value(false);
    final result = Completer<bool>();
    _queue.add((entry, isRetry, result));
    _publish();
    if (!_draining) unawaited(_drain());
    return result.future;
  }

  void cancel(String key) {
    final active = _active;
    if (active == null || view().cancelKey != key) return;
    active.attempt._cancel();
    _publish();
  }

  RoomSend? acknowledgeRestore(String key) {
    if (_restorations.firstOrNull?.key != key) return null;
    final restored = _restorations.removeFirst();
    _publish();
    return restored;
  }

  // Keep the latest acknowledged rows for a failed reopen. Once a row has
  // been observed on an authoritative read, a later successful read owns
  // whether it still appears in the current window.
  void reconcile(Iterable<RoomMessage> serverRows) {
    if (_confirmed.isEmpty) return;
    final byId = {for (final row in serverRows) row.id: row};
    _confirmed.removeWhere((id, row) => row.observed && !byId.containsKey(id));
    for (final row in serverRows) {
      if (_confirmed.containsKey(row.id)) {
        _confirmed[row.id] = (message: row, observed: true);
      }
    }
  }

  void removeConfirmed(String id) => _confirmed.remove(id);

  Future<void> _drain() async {
    _draining = true;
    try {
      while (_queue.isNotEmpty) {
        final (entry, isRetry, result) = _queue.removeFirst();
        final send = entry.send;
        final attempt = RoomSendAttempt(
          _publish,
          () => !_abandoned,
          entry.messageId,
        );
        _active = (entry: entry, attempt: attempt);
        _publish();
        String? serverId;
        Object? failure;
        try {
          serverId = await attempt._run(() => _dispatch(send, isRetry));
        } on Object catch (error) {
          failure = error;
        }
        _active = null;
        serverId ??= attempt.messageId;
        if (_abandoned) {
          result.complete(false);
          continue;
        }
        if (attempt.cancelled && serverId == null) {
          // Cancel may have lost the acknowledgement, not the write. Keep
          // the key for an unchanged re-Send without offering a Retry notice.
          entry.failure = null;
          _failed[send.key] = entry;
          _restorations.add(send);
          _publish();
          result.complete(false);
          continue;
        }
        entry.messageId = serverId;
        // The confirmation won a race with Cancel; don't restore a sent draft.
        if (attempt.cancelled) failure = null;
        final message = send.message.copyWith(id: serverId ?? send.message.id);
        if (serverId != null) {
          _restorations.removeWhere((draft) => draft.key == send.key);
          _confirmed.putIfAbsent(
            serverId,
            () => (message: message, observed: false),
          );
          if (_confirmed.length > 100) _confirmed.remove(_confirmed.keys.first);
        }
        final delivered = failure == null || serverId != null
            ? (send: send, message: _confirmed[serverId]?.message ?? message)
            : null;
        if (delivered != null) _refusedReadOnly = false;
        if (failure != null) {
          final reason = switch (failure) {
            _ when serverId != null => RoomSendFailure.attachments,
            ConnectionUplinkException() => RoomSendFailure.transport,
            RequestTimeoutException() => RoomSendFailure.unconfirmed,
            RemoteApiException(:final message, code: '1301')
                when message == 'Discussion is read-only for this request' =>
              RoomSendFailure.readOnly,
            _ => RoomSendFailure.rejected,
          };
          if (reason == RoomSendFailure.readOnly) {
            _refusedReadOnly = true;
            _restorations.add(send);
          } else {
            entry.failure = reason;
            _failed[send.key] = entry;
          }
          _publish(
            delivered: delivered,
            error: failure,
            failed: (send: send, reason: reason),
          );
        } else {
          _publish(delivered: delivered);
        }
        result.complete(failure == null);
      }
    } finally {
      _draining = false;
    }
  }

  void _publish({
    ({RoomSend send, RoomMessage message})? delivered,
    FailedRoomSend? failed,
    Object? error,
  }) {
    if (!_abandoned) {
      _changes.add((delivered: delivered, failed: failed, error: error));
    }
  }

  void _abandon() {
    _abandoned = true;
    _active?.attempt._cancel();
    while (_queue.isNotEmpty) {
      _queue.removeFirst().$3.complete(false);
    }
    _confirmed.clear();
    _failed.clear();
    _restorations.clear();
    _refusedReadOnly = false;
    _changes.add((delivered: null, failed: null, error: null));
    unawaited(_changes.close());
  }
}

typedef RoomOutboxUpdate = ({
  ({RoomSend send, RoomMessage message})? delivered,
  FailedRoomSend? failed,
  Object? error,
});
