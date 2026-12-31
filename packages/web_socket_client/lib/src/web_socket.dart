import 'dart:async';

import 'package:meta/meta.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_client/src/_web_socket_channel/_web_socket_channel.dart'
    if (dart.library.io) 'package:web_socket_client/src/_web_socket_channel/_web_socket_channel_io.dart'
    if (dart.library.js_interop) 'package:web_socket_client/src/_web_socket_channel/_web_socket_channel_html.dart';
import 'package:web_socket_client/src/_web_socket_connect/_web_socket_connect.dart'
    if (dart.library.io) 'package:web_socket_client/src/_web_socket_connect/_web_socket_connect_io.dart'
    if (dart.library.js_interop) 'package:web_socket_client/src/_web_socket_connect/_web_socket_connect_html.dart';
import 'package:web_socket_client/src/connection.dart';
import 'package:web_socket_client/web_socket_client.dart';

/// The default backoff strategy.
final _defaultBackoff = BinaryExponentialBackoff(
  initial: const Duration(milliseconds: 100),
  maximumStep: 7,
);

/// The default connection timeout duration.
const _defaultTimeout = Duration(seconds: 60);

/// Handshake hook for tests. Production code uses the platform `connect`.
typedef WebSocketConnector = Future<Object?> Function(
  String url, {
  Iterable<String>? protocols,
  Map<String, dynamic>? headers,
  Duration? pingInterval,
  String? binaryType,
});

/// {@template web_socket}
/// A reusable WebSocket client for Dart.
/// {@endtemplate}
class WebSocket {
  /// {@macro web_socket}
  ///
  /// [connectTimeout] limits each handshake independently of the cumulative
  /// retry backoff limit [timeout]. If omitted, both use [timeout].
  ///
  /// [reconnectDelayCap] limits the pause between attempts while offline
  /// without shrinking [timeout], the cumulative retry budget.
  ///
  /// Set [autoReconnect] to false when the application supervises retries.
  /// A failed dial or peer close then ends the connection stream instead.
  WebSocket(
    Uri uri, {
    Iterable<String>? protocols,
    Duration? pingInterval,
    Map<String, dynamic>? headers,
    Backoff? backoff,
    Duration? timeout,
    Duration? connectTimeout,
    Duration? reconnectDelayCap,
    bool autoReconnect = true,
    String? binaryType,
    @visibleForTesting WebSocketConnector? connect,
    @visibleForTesting WebSocketChannel Function(Object transport)?
        channelFactory,
  })  : _uri = uri,
        _protocols = protocols,
        _pingInterval = pingInterval,
        _headers = headers,
        _backoff = backoff ?? _defaultBackoff,
        _timeout = timeout ?? _defaultTimeout,
        _connectTimeout = connectTimeout ?? timeout ?? _defaultTimeout,
        _reconnectDelayCap = reconnectDelayCap,
        _autoReconnect = autoReconnect,
        _binaryType = binaryType,
        _connectOverride = connect,
        _channelFactory = channelFactory {
    _connect(_connectGeneration);
  }

  final Uri _uri;
  final Iterable<String>? _protocols;
  final Map<String, dynamic>? _headers;
  final Duration? _pingInterval;
  final Backoff _backoff;
  final Duration _timeout;
  final Duration _connectTimeout;
  final Duration? _reconnectDelayCap;
  final bool _autoReconnect;
  final String? _binaryType;
  final WebSocketConnector? _connectOverride;
  final WebSocketChannel Function(Object transport)? _channelFactory;

  final _messageController = StreamController<dynamic>.broadcast();
  final _connectionController = ConnectionController();
  StreamSubscription<dynamic>? _subscription;

  Timer? _backoffTimer;
  Duration _backoffDuration = Duration.zero;
  var _connectGeneration = 0;
  WebSocketChannel? _channel;

  bool get _isConnected {
    final connectionState = _connectionController.state;
    return connectionState is Connected ||
        connectionState is Reconnected ||
        connectionState is Disconnecting;
  }

  bool get _isReconnecting {
    return _connectionController.state == const Reconnecting();
  }

  bool get _isDisconnecting {
    return _connectionController.state == const Disconnecting();
  }

  bool _isClosedByClient = false;

  /// While disconnected, skip an in-flight dial and the retry timer and dial
  /// again now (for example when the network probe reports online).
  void nudgeReconnect() {
    if (!_autoReconnect || _isClosedByClient || _isConnected) return;
    _backoffTimer?.cancel();
    _backoffTimer = null;
    unawaited(_reconnect());
  }

  bool _connectStillCurrent(int generation) =>
      !_isClosedByClient && generation == _connectGeneration;

  Future<Object?> _openTransport(int generation) {
    final connectFn = _connectOverride ?? connect;
    final handshake = connectFn(
      _uri.toString(),
      protocols: _protocols,
      headers: _headers,
      pingInterval: _pingInterval,
      binaryType: _binaryType,
    );
    return handshake.timeout(
      _connectTimeout,
      onTimeout: () {
        // A timeout does not cancel the handshake. Close any socket it
        // returns later without touching the channel owned by the retry.
        unawaited(
          handshake.then<void>(
            _discardLateHandshake,
            onError: (Object _) {}, // Already timed out.
          ),
        );
        throw TimeoutException('Future not completed', _connectTimeout);
      },
    ).onError((Object error, StackTrace stackTrace) {
      if (!_connectStillCurrent(generation)) {
        throw _StaleConnectAttempt();
      }
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  WebSocketChannel _wrapTransport(Object? transport) {
    final resolved = transport;
    if (resolved == null) {
      throw StateError('connect returned null');
    }
    return _channelFactory?.call(resolved) ??
        getWebSocketChannel(resolved as dynamic);
  }

  Future<void> _connect(int generation) async {
    void attemptToReconnect([Object? error, StackTrace? stackTrace]) {
      if (!_connectStillCurrent(generation)) return;
      if (_isClosedByClient || _isReconnecting || _isDisconnecting) return;
      if (_backoffDuration >= _timeout) return _closeWithTimeout();
      _connectionController.add(
        Disconnected(
          code: _channel?.closeCode,
          reason: _channel?.closeReason,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      _channel = null;
      if (!_autoReconnect) return close();
      _reconnect();
    }

    try {
      final ws = await _openTransport(generation);
      if (!_connectStillCurrent(generation)) {
        _discardLateHandshake(ws);
        return;
      }

      final connectionState = _connectionController.state;
      if (connectionState is Reconnecting) {
        _connectionController.add(const Reconnected());
      } else if (connectionState is Connecting) {
        _connectionController.add(const Connected());
      }

      _channel = _wrapTransport(ws);
      _subscription?.cancel().ignore();
      // Tentura workaround (beyond PR #87) — remove with packages/web_socket_client
      // override when upstream also handles channel errors:
      // https://github.com/felangel/web_socket_client/pull/87
      // Without onError, WebSocketChannelException escapes as an unhandled
      // async error (Sentry fatal) while cancelOnError tears down.
      _subscription = _channel!.stream.listen(
        (message) {
          if (_messageController.isClosed) return;
          _messageController.add(message);
        },
        onError: attemptToReconnect,
        onDone: attemptToReconnect,
        cancelOnError: true,
      );
    } on _StaleConnectAttempt {
      return;
    } on Object catch (error, stackTrace) {
      // Tentura workaround — pair with Completer guards in
      // https://github.com/felangel/web_socket_client/pull/87:
      // StateError from Completer races is an Error, not Exception —
      // `on Exception` let it escape unhandled.
      attemptToReconnect(error, stackTrace);
    }
  }

  void _discardLateHandshake(Object? transport) {
    if (transport == null) return;
    try {
      _wrapTransport(transport).sink.close();
    } on Object {
      // Best effort — the attempt is already abandoned.
    }
  }

  Future<void> _reconnect() async {
    if (_backoffDuration >= _timeout) return _closeWithTimeout();
    if (_isClosedByClient || _isConnected) return;

    _connectionController.add(const Reconnecting());

    // A nudge can supersede a stalled handshake. Only the newest dial may
    // install a channel or schedule the next retry.
    final generation = ++_connectGeneration;
    await _connect(generation);
    if (!_connectStillCurrent(generation)) return;

    if (_isConnected) {
      _backoff.reset();
      _backoffTimer?.cancel();
      _backoffDuration = Duration.zero;
      return;
    }

    _backoffTimer?.cancel();
    final next = _cappedBackoff(_backoff.next());
    _backoffDuration = _backoffDuration + next;
    _backoffTimer = Timer(next, _reconnect);
  }

  Duration _cappedBackoff(Duration next) {
    final cap = _reconnectDelayCap;
    if (cap == null || next <= cap) return next;
    return cap;
  }

  void _closeWithTimeout() => close(1006, 'connection timeout');

  /// The stream of messages received from the WebSocket server.
  Stream<dynamic> get messages => _messageController.stream;

  /// The WebSocket [Connection].
  Connection get connection => _connectionController;

  /// The subprotocol selected by the server.
  ///
  /// This is initially empty. After the connection is established the value is
  /// set to the subprotocol selected by the server. If no subprotocol is
  /// negotiated the value will remain empty.
  String get protocol => _channel?.protocol ?? '';

  /// Enqueues the specified data to be transmitted
  /// to the server over the WebSocket connection.
  void send(dynamic message) => _channel?.sink.add(message);

  /// Closes the connection and frees any resources.
  void close([int? code, String? reason]) {
    if (_isClosedByClient) return;
    _isClosedByClient = true;
    _connectGeneration++;
    _backoffTimer?.cancel();
    _backoffDuration = Duration.zero;
    if (_isConnected) _connectionController.add(const Disconnecting());
    Future.wait<void>([
      if (_channel != null) _channel!.sink.close(code, reason),
    ]).whenComplete(() {
      _connectionController.add(Disconnected(code: code, reason: reason));
      _subscription?.cancel();
      _messageController.close();
      _connectionController.close();
    });
  }
}

final class _StaleConnectAttempt implements Exception {}
