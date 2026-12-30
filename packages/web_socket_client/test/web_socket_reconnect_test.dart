import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';
import 'package:web_socket_client/web_socket_client.dart';

const _catchUpBudget = Duration(seconds: 5);

WebSocket _outageSocket(WebSocketConnector connect) => WebSocket(
      Uri.parse('ws://example.test'),
      connectTimeout: const Duration(seconds: 8),
      reconnectDelayCap: const Duration(seconds: 1),
      backoff: BinaryExponentialBackoff(
        initial: const Duration(milliseconds: 250),
        maximumStep: 4,
      ),
      connect: connect,
    );

void main() {
  group('WebSocket reconnect timing', () {
    test('close before open schedules the next retry without connect timeout', () {
      fakeAsync((clock) {
        final attempts = <int>[];
        Future<Object?> connect(
          String url, {
          Iterable<String>? protocols,
          Map<String, dynamic>? headers,
          Duration? pingInterval,
          String? binaryType,
        }) {
          attempts.add(attempts.length + 1);
          return Future<Object?>.error(StateError('closed before open'));
        }

        _outageSocket(connect);
        final beforeDial = clock.elapsed;
        clock.elapse(const Duration(seconds: 1));

        expect(
          clock.elapsed - beforeDial,
          lessThan(const Duration(seconds: 8)),
        );
        expect(attempts.length, greaterThan(1));
      });
    });

    test(
      'nudgeReconnect retries within $_catchUpBudget once the server accepts',
      () {
        fakeAsync((clock) {
          var accepting = false;
          var dials = 0;

          Future<Object?> connect(
            String url, {
            Iterable<String>? protocols,
            Map<String, dynamic>? headers,
            Duration? pingInterval,
            String? binaryType,
          }) async {
            dials++;
            if (accepting) {
              throw StateError('pretend-open-without-channel');
            }
            return Future<Object?>.error(StateError('closed before open'));
          }

          final client = _outageSocket(connect);
          clock.elapse(const Duration(milliseconds: 500));
          final started = clock.elapsed;
          accepting = true;
          client.nudgeReconnect();
          clock.elapse(_catchUpBudget);

          expect(dials, greaterThan(1));
          expect(clock.elapsed - started, lessThanOrEqualTo(_catchUpBudget));
        });
      },
    );

    test('only the newest dial can schedule retries after a nudge', () {
      fakeAsync((clock) {
        final dials = <Completer<Object?>>[];
        Future<Object?> connect(
          String url, {
          Iterable<String>? protocols,
          Map<String, dynamic>? headers,
          Duration? pingInterval,
          String? binaryType,
        }) {
          dials.add(Completer<Object?>());
          return dials.last.future;
        }

        final client = _outageSocket(connect);
        dials.single.completeError(StateError('offline'));
        clock.elapse(const Duration(seconds: 1));
        expect(dials, hasLength(2));

        client.nudgeReconnect();
        clock.flushMicrotasks();
        expect(dials, hasLength(3));

        dials[1].completeError(StateError('superseded'));
        clock.elapse(_catchUpBudget);
        expect(dials, hasLength(3));

        dials[2].completeError(StateError('still offline'));
        clock.elapse(const Duration(seconds: 1));
        expect(dials, hasLength(4));
        client.close();
      });
    });

    test('a stale connect attempt does not change state after close', () {
      fakeAsync((clock) {
        final first = Completer<Object?>();
        var call = 0;

        Future<Object?> connect(
          String url, {
          Iterable<String>? protocols,
          Map<String, dynamic>? headers,
          Duration? pingInterval,
          String? binaryType,
        }) {
          call++;
          return call == 1 ? first.future : Future<Object?>.error('later');
        }

        final client = _outageSocket(connect);
        client.close();
        first.complete(Object());
        clock.flushMicrotasks();
        clock.elapse(const Duration(seconds: 1));

        expect(client.connection.state, isA<Disconnected>());
      });
    });
  });
}