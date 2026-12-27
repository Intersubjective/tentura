// Tagged like the suite it runs as a child, which needs MeritRank: it belongs
// to the server-mr gate, not to a plain pg step.
@Tags(['pg', 'mr'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';

/// How long the database goes silent once in each case. Longer than the test
/// runner's default limit, which the cases have overrun by far more than that
/// while a concurrent landing gate loaded the host.
const _stall = Duration(seconds: 35);

/// Stops a child that hangs instead of finishing or timing out by itself.
const _childDeadline = Duration(minutes: 5);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_SCAN_SLOW_HOST_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_constellation_slow_host',
  );
  final skipReason = await pgSkipReason(target);
  if (skipReason != null) {
    test('Postgres unavailable', () {}, skip: skipReason);
    return;
  }

  // Build the schema template first, so the child only has to clone it.
  setUpAll(() async {
    await target.recreate();
    await target.drop();
  });

  test(
    'the large constellation scan cases still pass when the database stalls '
    'for longer than the default time limit',
    () async {
      const sparse =
          'a sparse readable population is found with every candidate asked '
          'about at most once';
      const behindCap = 'rejected candidates behind the cap are never examined';

      // The child owns the database; this covers a killed child.
      addTearDown(target.drop);

      final proxy = await _StallingDatabaseProxy.start(
        host: target.adminEnv.pgHost,
        port: target.adminEnv.pgPort,
      );
      addTearDown(proxy.close);

      // The child keeps the time limits its own file declares.
      final child = await Process.start(
        Platform.resolvedExecutable,
        [
          'test',
          '--reporter=json',
          '--name=$sparse|$behindCap',
          'test/data/repository/constellation_discoverable_keyset_scan_pg_test.dart',
        ],
        environment: {
          ...Platform.environment,
          'POSTGRES_HOST': InternetAddress.loopbackIPv4.address,
          'POSTGRES_PORT': '${proxy.port}',
          'TENTURA_CONSTELLATION_DISCOVERABLE_KEYSET_PG_TEST_DB':
              target.databaseName,
          'TENTURA_PG_TESTS_REQUIRED': '1',
          // The isolation suite's pause hook must not leak into this run.
          'TENTURA_TEST_PAUSE_SPARSE_CONSTELLATION_FIXTURE': '0',
        },
      );
      final deadline = Timer(
        _childDeadline,
        () => child.kill(ProcessSignal.sigkill),
      );
      addTearDown(() {
        deadline.cancel();
        child.kill(ProcessSignal.sigkill);
      });
      final stdoutText = child.stdout.transform(utf8.decoder).join();
      final stderrText = child.stderr.transform(utf8.decoder).join();
      final exitCode = await child.exitCode;
      deadline.cancel();

      final stdoutLines = const LineSplitter().convert(await stdoutText);
      final output = '${stdoutLines.join('\n')}\n${await stderrText}';
      final events = [
        for (final line in stdoutLines)
          if (line.startsWith('{')) jsonDecode(line) as Map<String, dynamic>,
      ];
      final names = {
        for (final event in events)
          if (event['type'] == 'testStart')
            (event['test']! as Map<String, dynamic>)['id']:
                (event['test']! as Map<String, dynamic>)['name'] as String,
      };
      final done = [
        for (final event in events)
          if (event['type'] == 'testDone')
            (
              name: names[event['testID']] ?? 'unknown ${event['testID']}',
              result: event['result'] as String,
              skipped: event['skipped'] as bool,
            ),
      ];

      // Without both stalls the run below would prove nothing.
      expect(proxy.stalls, 2, reason: output);
      // Includes set-up and tear-down, which the reporter lists as tests.
      expect(
        [
          for (final outcome in done)
            if (outcome.result != 'success') outcome.name,
        ],
        isEmpty,
        reason: output,
      );
      // These names are how the two cases are selected: a rename goes here too.
      for (final name in [sparse, behindCap]) {
        expect(
          done.where((o) => o.name.endsWith(name) && !o.skipped),
          hasLength(1),
          reason: '$name must run, not be skipped.\n$output',
        );
      }
      expect(exitCode, 0, reason: output);
    },
    timeout: const Timeout(Duration(minutes: 7)),
  );
}

/// A TCP relay to Postgres that, once per case, holds back the reply to the
/// first Request fixture write for [_stall]. The write is outside a
/// transaction, so no database-side timeout fires while it waits.
final class _StallingDatabaseProxy {
  _StallingDatabaseProxy._(this._listener);

  static Future<_StallingDatabaseProxy> start({
    required String host,
    required int port,
  }) async {
    final proxy = _StallingDatabaseProxy._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    proxy._listener.listen((client) => proxy._relay(client, host, port));
    return proxy;
  }

  static final _requestWrite = RegExp(r'INSERT INTO public\.beacon\s*\(');
  static final _fixtureReset = RegExp(r'TRUNCATE|DELETE FROM public\.beacon\b');

  final ServerSocket _listener;
  final _sockets = <Socket>[];
  var _armed = true;

  /// How many replies were held back.
  int stalls = 0;

  int get port => _listener.port;

  Future<void> _relay(Socket client, String host, int port) async {
    final server = await Socket.connect(host, port);
    _sockets.addAll([client, server]);
    for (final socket in [client, server]) {
      socket.setOption(SocketOption.tcpNoDelay, true);
      // A peer that goes away mid-write is normal at the end of a run.
      unawaited(socket.done.then<void>((_) {}, onError: (_) {}));
    }

    var holdNextReply = false;
    // Chaining keeps later replies behind a held one, in order.
    var replies = Future<void>.value();
    client.listen(
      (bytes) {
        final sql = latin1.decode(bytes);
        if (_fixtureReset.hasMatch(sql)) _armed = true;
        if (_armed && _requestWrite.hasMatch(sql)) {
          _armed = false;
          holdNextReply = true;
        }
        server.add(bytes);
      },
      onError: (_) => server.destroy(),
      onDone: server.destroy,
    );
    server.listen(
      (bytes) {
        if (holdNextReply) {
          holdNextReply = false;
          stalls++;
          replies = replies.then((_) => Future<void>.delayed(_stall));
        }
        replies = replies.then((_) => client.add(bytes));
      },
      onError: (_) => client.destroy(),
      onDone: () => replies.whenComplete(client.destroy),
    );
  }

  Future<void> close() async {
    await _listener.close();
    for (final socket in _sockets) {
      socket.destroy();
    }
  }
}
