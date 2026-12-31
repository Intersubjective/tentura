import 'dart:async';
import 'dart:convert';

import 'package:tentura/data/service/remote_api_client/realtime_socket.dart';

/// Hands out [FakeRealtimeSocket]s and keeps every one it created.
final class FakeRealtimeSocketFactory implements RealtimeSocketFactory {
  final sockets = <FakeRealtimeSocket>[];

  @override
  RealtimeSocket create(Uri uri) {
    final socket = FakeRealtimeSocket();
    sockets.add(socket);
    return socket;
  }
}

/// A socket whose server side is played by the test. It stays silent until
/// the test calls [open], so a new socket is not a working connection yet.
final class FakeRealtimeSocket implements RealtimeSocket {
  final _connections =
      StreamController<RealtimeSocketConnectionState>.broadcast();
  final _messages = StreamController<Object?>.broadcast();

  final sent = <Object>[];

  /// While true the server answers each ping, as a healthy one does.
  bool answersPings = true;

  bool closed = false;

  int get pings => sent.where((frame) => _typeOf(frame) == 'ping').length;

  bool get authenticationRequested =>
      sent.any((frame) => _typeOf(frame) == 'auth');

  /// The server accepted the connection.
  void open() => _connections.add(RealtimeSocketConnectionState.connected);

  /// The connection dropped; the socket itself has not given up.
  void drop() => _connections.add(RealtimeSocketConnectionState.disconnected);

  /// A replacement transport is being negotiated by the socket client.
  void reconnecting() =>
      _connections.add(RealtimeSocketConnectionState.reconnecting);

  /// The server accepted a replacement transport. It still needs to auth.
  void reconnect() =>
      _connections.add(RealtimeSocketConnectionState.reconnected);

  /// The socket gave up for good.
  void terminate() => unawaited(_connections.close());

  void acceptAuthentication() => _receive({
    'type': 'auth',
    'intent': 'sign_in',
    'result': 'success',
  });

  void rejectAuthentication() => _receive({
    'type': 'auth',
    'intent': 'sign_in',
    'result': 'failure',
  });

  void pong() => _receive({'type': 'pong'});

  void _receive(Map<String, Object?> message) =>
      _messages.add(jsonEncode(message));

  static Object? _typeOf(Object frame) =>
      (jsonDecode(frame as String) as Map<String, dynamic>)['type'];

  @override
  Stream<RealtimeSocketConnectionState> get connection => _connections.stream;

  @override
  Stream<Object?> get messages => _messages.stream;

  @override
  void send(Object message) {
    sent.add(message);
    if (answersPings && _typeOf(message) == 'ping') pong();
  }

  @override
  void nudgeReconnect() {}

  @override
  Future<void> close() async {
    closed = true;
  }
}
