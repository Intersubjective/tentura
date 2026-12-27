/// One server worker in an isolate of its own, and an owner that ends the
/// process with exit(0) once the worker acknowledges the stop, as the real
/// entrypoint does. The server, the worker's stop handshake and the dependency
/// reset are real; the dependencies themselves are stand-ins.
///
/// Arguments: `web` or `task`, then
/// - `slow-log`: writing the worker's stop line takes a while;
/// - `hold-disposal`: dependency disposal lasts until a line arrives on stdin.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:get_it/get_it.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/workers/task_worker.dart';
import 'package:tentura_server/app/workers/web_worker.dart';
import 'package:tentura_server/data/service/pg_notification_connection.dart';
import 'package:tentura_server/data/service/pg_notification_service.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:tentura_server/env.dart';

import 'task_worker_harness.dart';

/// Long enough for an owner that was acknowledged too early to exit first.
const _slowWrite = Duration(seconds: 2);

typedef _Start = ({
  String worker,
  String mode,
  SendPort acknowledgements,
  SendPort control,
});

Future<void> main(List<String> args) async {
  final [worker, mode] = args;
  final acknowledgements = ReceivePort();
  final control = ReceivePort();
  final input = StreamIterator(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
  SendPort? commands;
  int? port;

  control.listen((message) async {
    if (message is int) {
      port = message;
      commands!.send(null);
    } else if (message is SendPort) {
      await input.moveNext();
      message.send(null);
    }
  });
  acknowledgements.listen((message) async {
    if (message is SendPort) {
      commands = message;
      // The web worker is stopped once it listens.
      if (worker == 'task') message.send(null);
      return;
    }
    // Nothing may run between the acknowledgement and the exit here.
    if (mode == 'slow-log') exit(0);
    stdout.writeln('STOP_ACKNOWLEDGED');
    if (port case final listened?) {
      try {
        (await Socket.connect('127.0.0.1', listened)).destroy();
        stdout.writeln('PORT_OPEN');
      } on SocketException {
        stdout.writeln('PORT_CLOSED');
      }
    }
    await stdout.flush();
    exit(0);
  });

  await Isolate.spawn(
    _serve,
    (
      worker: worker,
      mode: mode,
      acknowledgements: acknowledgements.sendPort,
      control: control.sendPort,
    ),
    debugName: worker == 'web' ? 'Worker #0' : 'Task worker',
  );
}

Future<void> _serve(_Start start) => runZoned(
  () async {
    Future<void> dispose() async {
      if (start.mode != 'hold-disposal') return;
      final release = ReceivePort();
      print('DISPOSAL_STARTED');
      start.control.send(release.sendPort);
      await release.first;
      print('DISPOSAL_FINISHED');
    }

    final params = (sendPort: start.acknowledgements, env: Env.test());
    final graph = GetIt.asNewInstance();
    if (start.worker == 'web') {
      graph.registerSingletonAsync<RootRouter>(
        () async => _Router(),
        dispose: (_) => dispose(),
      );
      await serveWeb(
        params,
        configureGraph: (_) async => graph,
        onListening: start.control.send,
      );
    } else {
      final notifications = await PgNotificationService.createForTesting(
        params.env,
        _Connector(),
      );
      graph
        ..registerSingletonAsync<PgNotificationService>(
          () async => notifications,
          dispose: (_) => dispose(),
        )
        ..registerSingletonAsync<TaskWorkerCase>(
          () async => TaskWorkerHarness().worker,
        );
      await serveTask(params, configureGraph: (_) async => graph);
    }
  },
  zoneSpecification: ZoneSpecification(
    print: (self, parent, zone, line) {
      if (start.mode == 'slow-log' && line.contains(' stoped at ')) {
        sleep(_slowWrite);
      }
      parent.print(zone, line);
    },
  ),
);

final class _Router implements RootRouter {
  @override
  Handler routeHandler() =>
      (_) => Response.ok('stop order probe');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final class _Connector implements PgNotificationConnector {
  @override
  Future<PgNotificationConnection> open(
    Endpoint endpoint, {
    required ConnectionSettings settings,
  }) async => _Connection();
}

final class _Connection implements PgNotificationConnection {
  @override
  /// Never closes: a closed channel would start reconnecting.
  Stream<String> channel(String name) => _silent.stream;

  final _silent = StreamController<String>.broadcast();

  @override
  Future<void> listen(String channel) async {}

  @override
  Future<void> notify(String channel, String payload) async {}

  @override
  Future<void> close() async {}
}
