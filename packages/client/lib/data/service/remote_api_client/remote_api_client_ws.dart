import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'package:tentura_root/domain/enums.dart' show WebSocketState;
import 'package:tentura/features/auth/domain/exception.dart';

import '../app_version.dart';
import 'auth_box.dart';
import 'realtime_socket.dart';
import 'realtime_transport_status.dart';
import 'remote_api_client_base.dart';

base mixin RemoteApiClientWs on RemoteApiClientBase {
  static const _pingFrame = '{"type":"ping"}';

  final _messagesController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _stateController = StreamController<WebSocketState>.broadcast();
  final _transportStatusController =
      StreamController<RealtimeTransportStatus>.broadcast();
  final _minClientVersionController = StreamController<String>.broadcast();
  final _logger = Logger('RemoteApiClientWs');
  final _random = Random();

  String? _lastEmittedMinClientVersion;
  String? _boundAccountId;
  int _connectionEpoch = 0;
  int? _activeSocketEpoch;
  int _authFailuresOnSocket = 0;
  bool _opened = false;
  DateTime? _authenticatedAt;
  String? _sentBearer;
  int _supervisorFailures = 0;
  bool _reconstructing = false;
  bool _disposed = false;

  Timer? _pingTimer;
  Timer? _authDeadlineTimer;
  Timer? _authRetryTimer;
  Timer? _socketReplacementTimer;
  DateTime? _lastPongAt;

  RealtimeSocket? _webSocket;
  StreamSubscription<Object?>? _messagesSubscription;
  StreamSubscription<RealtimeSocketConnectionState>? _stateSubscription;

  WebSocketState _webSocketState = WebSocketState.disconnected;
  RealtimeTransportStatus _transportStatus =
      const RealtimeTransportStatus.unbound(connectionEpoch: 0);

  String get wsEndpointUrl;
  Duration get wsPingInterval;
  RealtimeSocketFactory get realtimeSocketFactory;

  @visibleForTesting
  Duration get realtimeAuthAcknowledgementTimeout =>
      const Duration(seconds: 10);

  @visibleForTesting
  Duration get realtimePongTimeout => Duration(
    microseconds: max(
      const Duration(seconds: 10).inMicroseconds,
      wsPingInterval.inMicroseconds * 3,
    ),
  );

  @override
  Stream<Map<String, dynamic>> get webSocketMessages =>
      _messagesController.stream;

  Stream<String> get minClientVersionStream =>
      _minClientVersionController.stream;

  @override
  String? get realtimeAccountId => _boundAccountId;

  Stream<RealtimeTransportStatus> get realtimeTransportStatus async* {
    yield _transportStatus;
    yield* _transportStatusController.stream;
  }

  Stream<WebSocketState> get webSocketState async* {
    yield _webSocketState;
    yield* _stateController.stream;
  }

  /// The live socket (re)connected: the server is reachable again. Mobile has
  /// no browser online signal, so without this the offline banner would wait
  /// for the next HTTP answer (#654).
  @protected
  void onRealtimeServerReached() {}

  /// Starts realtime only after an auth flow has returned its authoritative ID.
  Future<void> bindRealtimeAccount(String accountId) async {
    if (accountId.isEmpty) {
      throw ArgumentError.value(accountId, 'accountId', 'must not be empty');
    }
    if (_disposed) {
      throw StateError('RemoteApiClientWs is disposed');
    }
    if (_boundAccountId == accountId) {
      return;
    }

    await _teardownSocket(sendSignOut: _boundAccountId != null);
    _boundAccountId = accountId;
    _supervisorFailures = 0;
    await _startSocket(RealtimeReconnectCause.initial);
  }

  Future<void> unbindRealtimeAccount() async {
    _boundAccountId = null;
    _activeSocketEpoch = null;
    _connectionEpoch++;
    await _teardownSocket(sendSignOut: true);
    _emitTransportStatus(
      RealtimeTransportStatus.unbound(connectionEpoch: _connectionEpoch),
    );
  }

  @override
  @mustCallSuper
  Future<void> dropAuth() async {
    await unbindRealtimeAccount();
    await super.dropAuth();
  }

  @override
  @mustCallSuper
  Future<void> close() async {
    await unbindRealtimeAccount();
    await super.close();
    if (_disposed) return;
    _disposed = true;
    await _messagesController.close();
    await _stateController.close();
    await _transportStatusController.close();
    await _minClientVersionController.close();
  }

  @override
  void webSocketSend(Object message) {
    if (_transportStatus.phase == RealtimeTransportPhase.authenticated) {
      _webSocket?.send(message);
    }
  }

  @override
  void requireUpgrade() {
    if (requiresUpgrade || _disposed) return;
    super.requireUpgrade();
    // Keep the account pin for HTTP, but end the realtime outage episode:
    // there is no catch-up to wait for until a new build is loaded.
    _activeSocketEpoch = null;
    _emitTransportStatus(
      RealtimeTransportStatus.unbound(connectionEpoch: ++_connectionEpoch),
    );
    unawaited(_teardownSocket(sendSignOut: false));
  }

  /// Probe a live socket on resume. Neither a visibility change nor an online
  /// event is proof of a healthy connection; never bypass a pending retry.
  void checkRealtimeNow() {
    if (_boundAccountId == null ||
        requiresUpgrade ||
        _disposed ||
        _socketReplacementTimer != null ||
        _authRetryTimer != null) {
      return;
    }
    final socket = _webSocket;
    if (socket == null) return;
    if (_transportStatus.phase == RealtimeTransportPhase.authenticated) {
      _lastPongAt = DateTime.timestamp();
      socket.send(_pingFrame);
    } else if (_transportStatus.phase == RealtimeTransportPhase.disconnected) {
      unawaited(_reconstructSocket(RealtimeReconnectCause.network));
    }
  }

  Future<void> _startSocket(RealtimeReconnectCause cause) async {
    final accountId = _boundAccountId;
    if (accountId == null || _disposed || requiresUpgrade) return;

    final wsUri = Uri.parse(wsEndpointUrl);
    final socket = realtimeSocketFactory.create(
      wsUri.replace(scheme: wsUri.scheme == 'https' ? 'wss' : 'ws'),
    );
    final epoch = ++_connectionEpoch;
    _activeSocketEpoch = epoch;
    _webSocket = socket;
    _opened = false;
    _authFailuresOnSocket = 0;
    _lastPongAt = null;
    _lastEmittedMinClientVersion = null;
    _emitTransportStatus(
      RealtimeTransportStatus(
        accountId: accountId,
        connectionEpoch: epoch,
        phase: RealtimeTransportPhase.connecting,
        cause: cause,
      ),
    );

    _stateSubscription = socket.connection.listen(
      (state) => _onConnectionChanged(state, epoch, cause),
      onError: (Object error, StackTrace stackTrace) {
        _logger.fine('Realtime socket connection error', error, stackTrace);
      },
      onDone: () => _onSocketDone(epoch),
      cancelOnError: false,
    );
    _messagesSubscription = socket.messages.listen(
      (message) => _onMessage(message, epoch, cause),
      onError: (Object error, StackTrace stackTrace) {
        _logger.fine('Realtime socket message error', error, stackTrace);
      },
      cancelOnError: false,
    );
  }

  void _onConnectionChanged(
    RealtimeSocketConnectionState state,
    int epoch,
    RealtimeReconnectCause cause,
  ) {
    if (!_isCurrentEpoch(epoch)) return;
    switch (state) {
      case RealtimeSocketConnectionState.upgradeRequired:
        requireUpgrade();
      case RealtimeSocketConnectionState.connected:
        _opened = true;
        onRealtimeServerReached();
        unawaited(_authenticate(epoch, cause));
      case RealtimeSocketConnectionState.reconnected:
        // The deployed web build may have changed even if the floor stayed put.
        _lastEmittedMinClientVersion = null;
        _opened = true;
        onRealtimeServerReached();
        unawaited(_authenticate(epoch, RealtimeReconnectCause.network));
      case RealtimeSocketConnectionState.connecting:
      case RealtimeSocketConnectionState.reconnecting:
        _emitBoundStatus(
          epoch: epoch,
          phase: RealtimeTransportPhase.connecting,
          cause: RealtimeReconnectCause.network,
        );
      case RealtimeSocketConnectionState.disconnected:
        _stopAuthenticatedTimers();
        _emitBoundStatus(
          epoch: epoch,
          phase: RealtimeTransportPhase.disconnected,
          cause: RealtimeReconnectCause.network,
        );
    }
  }

  Future<void> _authenticate(
    int epoch,
    RealtimeReconnectCause cause,
  ) async {
    if (!_isCurrentEpoch(epoch)) return;
    _authRetryTimer?.cancel();
    _authRetryTimer = null;
    _authDeadlineTimer?.cancel();
    _emitBoundStatus(
      epoch: epoch,
      phase: RealtimeTransportPhase.authenticating,
      cause: cause,
    );
    _authDeadlineTimer = Timer(
      realtimeAuthAcknowledgementTimeout,
      () => _handleAuthenticationFailure(
        epoch,
        cause,
        TimeoutException('Realtime authentication acknowledgement timed out'),
      ),
    );

    try {
      final bearer = (await getAuthToken()).accessToken;
      final version = await readAppVersion();
      if (!_isCurrentEpoch(epoch) || _authRetryTimer != null) return;
      _sentBearer = bearer;
      _webSocket?.send(
        jsonEncode({
          'type': 'auth',
          'intent': AuthRequestIntent.cnameSignIn,
          'token': bearer,
          'client_version': version,
        }),
      );
    } on Object catch (error, stackTrace) {
      _logger.fine(
        'Realtime authentication frame construction failed',
        error,
        stackTrace,
      );
      _handleAuthenticationFailure(epoch, cause, error);
    }
  }

  void _handleAuthenticationFailure(
    int epoch,
    RealtimeReconnectCause cause,
    Object error,
  ) {
    if (!_isCurrentEpoch(epoch)) return;
    if (_authRetryTimer != null || _socketReplacementTimer != null) return;
    _authDeadlineTimer?.cancel();
    if (error is AuthSessionAccountChangedException) {
      _emitBoundStatus(
        epoch: epoch,
        phase: RealtimeTransportPhase.disconnected,
        cause: cause,
      );
      unawaited(_teardownSocket(sendSignOut: false));
      return;
    }
    if (_sentBearer case final bearer?) {
      invalidateAuthToken(bearer);
      _sentBearer = null;
    }
    _authFailuresOnSocket++;
    _authRetryTimer = Timer(_retryDelay(++_supervisorFailures), () {
      _authRetryTimer = null;
      if (!_isCurrentEpoch(epoch)) return;
      if (_authFailuresOnSocket >= 3) {
        unawaited(
          _reconstructSocket(RealtimeReconnectCause.authenticationFailure),
        );
      } else {
        unawaited(_authenticate(epoch, cause));
      }
    });
  }

  void _onMessage(
    Object? messageRaw,
    int epoch,
    RealtimeReconnectCause cause,
  ) {
    if (!_isCurrentEpoch(epoch)) return;
    final message = _decodeMessage(messageRaw);
    if (message == null) return;

    switch (message['type']) {
      case 'pong':
        _lastPongAt = DateTime.timestamp();
        // An auth acknowledgement followed by an immediate close is still a
        // failed attempt. Reset only on a live pong after a stable interval.
        final since = _authenticatedAt;
        if (since != null &&
            clock.now().difference(since) >= const Duration(seconds: 10)) {
          _supervisorFailures = 0;
        }
        final raw = message['min_client_version'];
        if (raw is String &&
            raw.isNotEmpty &&
            raw != _lastEmittedMinClientVersion) {
          _lastEmittedMinClientVersion = raw;
          if (!_minClientVersionController.isClosed) {
            _minClientVersionController.add(raw);
          }
        }

      case 'auth':
        if (message['intent'] == AuthRequestIntent.cnameSignOut) {
          _stopAuthenticatedTimers();
          _emitBoundStatus(
            epoch: epoch,
            phase: RealtimeTransportPhase.disconnected,
            cause: cause,
          );
          return;
        }
        if (message['result'] == 'upgrade_required') {
          requireUpgrade();
        } else if (message['result'] == 'success') {
          _onAuthenticated(epoch, cause);
        } else {
          _handleAuthenticationFailure(
            epoch,
            cause,
            StateError('Realtime authentication rejected'),
          );
        }

      default:
        if (message['error'] != null &&
            _transportStatus.phase == RealtimeTransportPhase.authenticating) {
          _handleAuthenticationFailure(
            epoch,
            cause,
            StateError('Realtime authentication error'),
          );
          return;
        }
        if (!_messagesController.isClosed) {
          _messagesController.add(message);
        }
    }
  }

  void _onAuthenticated(int epoch, RealtimeReconnectCause cause) {
    if (!_isCurrentEpoch(epoch) ||
        _transportStatus.phase != RealtimeTransportPhase.authenticating) {
      return;
    }
    _authDeadlineTimer?.cancel();
    _authRetryTimer?.cancel();
    _authRetryTimer = null;
    _sentBearer = null;
    _authenticatedAt = clock.now();
    _lastPongAt = DateTime.timestamp();
    _emitBoundStatus(
      epoch: epoch,
      phase: RealtimeTransportPhase.authenticated,
      cause: cause,
    );
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(
      wsPingInterval,
      (_) => _onPingTimer(epoch),
    );
  }

  void _onPingTimer(int epoch) {
    if (!_isCurrentEpoch(epoch) ||
        _transportStatus.phase != RealtimeTransportPhase.authenticated) {
      return;
    }
    final lastPongAt = _lastPongAt;
    if (lastPongAt != null &&
        DateTime.timestamp().difference(lastPongAt) >= realtimePongTimeout) {
      unawaited(_reconstructSocket(RealtimeReconnectCause.pongTimeout));
      return;
    }
    _webSocket?.send(_pingFrame);
  }

  void _onSocketDone(int epoch) {
    if (!_isCurrentEpoch(epoch) || _socketReplacementTimer != null) return;
    _stopAuthenticatedTimers();
    _emitBoundStatus(
      epoch: epoch,
      phase: RealtimeTransportPhase.disconnected,
      cause: RealtimeReconnectCause.terminalSocket,
    );
    // An auth rejection and the close that follows it are one failure.
    if (_authRetryTimer == null) _supervisorFailures++;
    _authRetryTimer?.cancel();
    _authRetryTimer = null;
    final delay = _retryDelay(_supervisorFailures);
    // Keep pure network outages responsive (3 s dial + at most 1 s wait).
    const networkCap = Duration(seconds: 1);
    _socketReplacementTimer = Timer(
      !_opened && delay > networkCap ? networkCap : delay,
      () {
        _socketReplacementTimer = null;
        if (_isCurrentEpoch(epoch)) {
          // This socket is already terminal. Draining its closed streams
          // must not delay the next attempt or cancel its subscriptions.
          _activeSocketEpoch = null;
          unawaited(_teardownSocket(sendSignOut: false));
          unawaited(_startSocket(RealtimeReconnectCause.terminalSocket));
        }
      },
    );
  }

  Future<void> _reconstructSocket(RealtimeReconnectCause cause) async {
    if (_reconstructing || _boundAccountId == null || _disposed) return;
    _reconstructing = true;
    try {
      _activeSocketEpoch = null;
      await _teardownSocket(sendSignOut: false);
      if (_boundAccountId != null && !_disposed) {
        await _startSocket(cause);
      }
    } finally {
      _reconstructing = false;
    }
  }

  Future<void> _teardownSocket({required bool sendSignOut}) async {
    _stopAuthenticatedTimers();
    _authRetryTimer?.cancel();
    _authRetryTimer = null;
    _socketReplacementTimer?.cancel();
    _socketReplacementTimer = null;

    final socket = _webSocket;
    _webSocket = null;
    if (sendSignOut &&
        socket != null &&
        _transportStatus.phase == RealtimeTransportPhase.authenticated) {
      socket.send(
        '{"type":"auth","intent":"${AuthRequestIntent.cnameSignOut}"}',
      );
    }
    final messages = _messagesSubscription?.cancel();
    final states = _stateSubscription?.cancel();
    _messagesSubscription = null;
    _stateSubscription = null;
    await Future.wait<void>([?messages, ?states, ?socket?.close()]);
  }

  void _stopAuthenticatedTimers() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _authenticatedAt = null;
    _sentBearer = null;
    _authDeadlineTimer?.cancel();
    _authDeadlineTimer = null;
  }

  void _emitBoundStatus({
    required int epoch,
    required RealtimeTransportPhase phase,
    required RealtimeReconnectCause cause,
  }) {
    final accountId = _boundAccountId;
    if (accountId == null || !_isCurrentEpoch(epoch)) return;
    _emitTransportStatus(
      RealtimeTransportStatus(
        accountId: accountId,
        connectionEpoch: epoch,
        phase: phase,
        cause: cause,
      ),
    );
  }

  void _emitTransportStatus(RealtimeTransportStatus status) {
    if (status == _transportStatus) return;
    _transportStatus = status;
    if (!_transportStatusController.isClosed) {
      _transportStatusController.add(status);
    }

    final nextWebSocketState =
        status.phase == RealtimeTransportPhase.authenticated
        ? WebSocketState.connected
        : WebSocketState.disconnected;
    if (nextWebSocketState != _webSocketState && !_stateController.isClosed) {
      _stateController.add(_webSocketState = nextWebSocketState);
    }
  }

  bool _isCurrentEpoch(int epoch) =>
      !_disposed &&
      _boundAccountId != null &&
      _activeSocketEpoch == epoch &&
      _webSocket != null;

  Duration _retryDelay(int attempt) =>
      retryDelay(attempt, jitterMilliseconds: _random.nextInt(251));

  Map<String, dynamic>? _decodeMessage(Object? messageRaw) {
    if (messageRaw is! String) {
      _logger.fine('Ignored non-string realtime frame');
      return null;
    }
    try {
      final decoded = jsonDecode(messageRaw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on Object catch (error, stackTrace) {
      _logger.fine('Ignored malformed realtime frame', error, stackTrace);
      return null;
    }
  }
}
