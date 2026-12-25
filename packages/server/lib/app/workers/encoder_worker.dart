import 'dart:async';
import 'dart:isolate';

import 'package:tentura_server/data/service/native_query_encoder.dart';
import 'package:tentura_server/data/service/shared_query_encoder.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/env.dart';

typedef LoadQueryEncoder = Future<QueryEncoderPort> Function(Env env);

typedef _EncoderStart = ({
  SendPort commands,
  SendPort results,
  Env env,
  LoadQueryEncoder load,
});

/// The one encoder isolate of this process, owned by the main isolate.
///
/// Workers send [SharedEncoderRequest]s to [requests]. The owner stands between
/// them and the encoder, so that it alone knows who is waiting, and can answer
/// when the encoder is loading, busy past the deadline, stopped or dead.
final class EncoderWorker {
  EncoderWorker._(this._timeout) {
    _requests.listen((message) => _serve(message as SharedEncoderRequest));
    _commandPort.listen((port) => _loaded(port as SendPort));
    _results.listen((message) {
      final (id, encoding) = message as (int, QueryEncoding);
      // Nobody waits any more for a result that comes after the deadline.
      _waiting.remove(id)?.complete(encoding);
    });
    _exit.listen((_) => _exited());
  }

  /// Returns at once; the encoder loads while the server already serves.
  static Future<EncoderWorker> spawn({
    required Env env,
    LoadQueryEncoder load = NativeQueryEncoder.load,
  }) async {
    final worker = EncoderWorker._(env.semanticSearchTimeout);
    worker._isolate = await Isolate.spawn(
      _runEncoder,
      (
        commands: worker._commandPort.sendPort,
        results: worker._results.sendPort,
        env: env,
        load: load,
      ),
      onExit: worker._exit.sendPort,
      debugName: 'Encoder',
    );
    return worker;
  }

  final Duration _timeout;
  final _requests = ReceivePort();
  final _commandPort = ReceivePort();
  final _results = ReceivePort();
  final _exit = ReceivePort();
  final _ended = Completer<void>();
  final _waiting = <int, Completer<QueryEncoding>>{};
  late final Isolate _isolate;
  var _lastId = 0;
  var _stopping = false;

  /// Set only while the encoder can take queries.
  SendPort? _commands;

  SendPort get requests => _requests.sendPort;

  SemanticSearchState get _state => switch (_commands) {
    _? => SemanticSearchState.ready,
    null when _ended.isCompleted => SemanticSearchState.degraded,
    null => SemanticSearchState.unavailable,
  };

  Future<void> _serve(SharedEncoderRequest request) async {
    request.reply.send(switch (request) {
      EncoderStatusRequest() => _state,
      EncodeQueryRequest(:final query) => await _encode(query),
    });
  }

  Future<QueryEncoding> _encode(String query) async {
    final commands = _commands;
    if (commands == null) return const QueryEncodingUnavailable();
    final id = ++_lastId;
    final answer = _waiting[id] = Completer();
    commands.send((id, query));
    return answer.future.timeout(
      _timeout,
      onTimeout: () {
        _waiting.remove(id);
        return const QueryEncodingUnavailable();
      },
    );
  }

  void _loaded(SendPort commands) {
    if (_stopping) {
      commands.send(null);
    } else {
      _commands = commands;
    }
  }

  void _exited() {
    _commands = null;
    _ended.complete();
    _refuseWaiting();
  }

  void _refuseWaiting() {
    for (final answer in _waiting.values) {
      answer.complete(const QueryEncodingUnavailable());
    }
    _waiting.clear();
  }

  /// Answers everyone who waits, then ends the encoder isolate. Later requests
  /// are still answered, until [close].
  Future<void> stop() async {
    _stopping = true;
    _commands?.send(null);
    _commands = null;
    _refuseWaiting();
    await _ended.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        print('Timeout on close isolate [Encoder]');
        _isolate.kill(priority: Isolate.immediate);
      },
    );
  }

  void close() {
    _requests.close();
    _commandPort.close();
    _results.close();
    _exit.close();
  }
}

/// Loads the encoder once and serves it until told to stop. Any failure to
/// load ends the isolate, which its owner sees.
Future<void> _runEncoder(_EncoderStart start) async {
  final QueryEncoderPort encoder;
  try {
    encoder = await start.load(start.env);
  } on Object catch (error) {
    print('Encoder failed to load: $error');
    return;
  }
  final commands = ReceivePort();
  start.commands.send(commands.sendPort);
  print('Encoder started at ${DateTime.timestamp()}');
  await for (final command in commands) {
    // Anything but a query means stop command
    if (command is! (int, String)) break;
    unawaited(_answer(encoder, command, start.results));
  }
  if (encoder is NativeQueryEncoder) encoder.close();
  print('Encoder stoped at ${DateTime.timestamp()}');
  // Queries still running have been answered by the owner.
  Isolate.exit();
}

Future<void> _answer(
  QueryEncoderPort encoder,
  (int, String) command,
  SendPort results,
) async {
  final (id, query) = command;
  QueryEncoding encoding;
  try {
    encoding = await encoder.encode(query);
  } on Object {
    // Not logged: the error may quote the query.
    encoding = const QueryEncodingUnavailable();
  }
  results.send((id, encoding));
}
