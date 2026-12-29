@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;
import 'package:web_socket_client/web_socket_client.dart' as client;

@JS('Proxy')
extension type _ConstructorProxy._(JSObject _) implements JSObject {
  external factory _ConstructorProxy(JSFunction target, JSObject handler);
}

/// The browser-facing socket with a handshake the test can release on demand.
/// The real adapter still subscribes to DOM events and builds its own channel.
class _HeldHandshake {
  _HeldHandshake() {
    readyState = web.WebSocket.CONNECTING;
    target.setProperty('close'.toJS, _close.toJS);
  }

  final target = web.EventTarget();

  int get readyState =>
      target.getProperty<JSNumber>('readyState'.toJS).toDartInt;
  set readyState(int value) =>
      target.setProperty('readyState'.toJS, value.toJS);

  void release() {
    // Closing a pending browser handshake also prevents a later open event.
    if (readyState != web.WebSocket.CONNECTING) return;
    readyState = web.WebSocket.OPEN;
    target.dispatchEvent(web.Event('open'));
  }

  void receive(String data) {
    target.dispatchEvent(
      web.MessageEvent('message', web.MessageEventInit(data: data.toJS)),
    );
  }

  void _close([JSNumber? code]) {
    final value = code?.toDartInt;
    if (value != null && value != 1000 && (value < 3000 || value > 4999)) {
      throw ArgumentError.value(value, 'code', 'Invalid browser close code');
    }
    if (readyState >= web.WebSocket.CLOSING) return;
    readyState = web.WebSocket.CLOSING;
    scheduleMicrotask(() {
      readyState = web.WebSocket.CLOSED;
      target.dispatchEvent(web.CloseEvent('close'));
    });
  }
}

void main() {
  test('disposes of a late browser handshake without disrupting the retry', () {
    final attempts = <_HeldHandshake>[];
    final key = 'WebSocket'.toJS;
    final nativeConstructor = globalContext.getProperty<JSFunction>(key);
    addTearDown(() => globalContext.setProperty(key, nativeConstructor));
    globalContext.setProperty(
      key,
      _ConstructorProxy(
        nativeConstructor,
        JSObject()..setProperty(
          'construct'.toJS,
          (() {
            final attempt = _HeldHandshake();
            attempts.add(attempt);
            return attempt.target;
          }).toJS,
        ),
      ),
    );

    fakeAsync((clock) {
      const deadline = Duration(seconds: 1);
      const retryDelay = Duration(milliseconds: 10);
      final socket = client.WebSocket(
        Uri.parse('ws://example.invalid'),
        connectTimeout: deadline,
        backoff: const client.ConstantBackoff(retryDelay),
      );
      final received = <Object?>[];
      final messages = socket.messages.listen(received.add);
      try {
        final expired = attempts.single;
        clock.elapse(deadline + retryDelay);
        final retry = attempts.skip(1).first;
        retry.release();
        clock.flushMicrotasks();
        retry.receive('before the late handshake');
        clock.flushMicrotasks();
        expect(received, ['before the late handshake']);

        expired.release();
        clock.flushMicrotasks();
        expect(
          expired.readyState,
          web.WebSocket.CLOSED,
          reason: 'the expired attempt must not leave a browser socket open',
        );
        expect(retry.readyState, web.WebSocket.OPEN);
        retry.receive('after the late handshake');
        clock.flushMicrotasks();
        expect(received, [
          'before the late handshake',
          'after the late handshake',
        ]);
      } finally {
        socket.close();
        unawaited(messages.cancel());
        clock.flushMicrotasks();
      }
    });
  });
}
