import 'dart:async';
import 'dart:isolate';

import 'package:postgres/postgres.dart' show ServerException;

import 'package:tentura_server/data/repository/encoder_run_repository.dart';
import 'package:tentura_server/data/repository/search_index_repository.dart';
import 'package:tentura_server/data/service/native_query_encoder.dart';
import 'package:tentura_server/data/service/server_session.dart';
import 'package:tentura_server/data/service/shared_query_encoder.dart';
import 'package:tentura_server/domain/port/index_encoder_port.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/use_case/search_indexing_case.dart';
import 'package:tentura_server/env.dart';

typedef LoadQueryEncoder = Future<QueryEncoderPort> Function(Env env);

typedef _EncoderStart = ({
  SendPort runs,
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
  EncoderWorker._(this._env) {
    _requests.listen((message) => _serve(message as SharedEncoderRequest));
    _runs.listen((id) => _run = id as int);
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
    final worker = EncoderWorker._(env);
    worker._isolate = await Isolate.spawn(
      _runEncoder,
      (
        runs: worker._runs.sendPort,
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

  final Env _env;
  final _requests = ReceivePort();
  final _runs = ReceivePort();
  final _commandPort = ReceivePort();
  final _results = ReceivePort();
  final _exit = ReceivePort();
  final _ended = Completer<void>();
  final _waiting = <int, Completer<QueryEncoding>>{};
  late final Isolate _isolate;
  var _lastId = 0;
  var _stopping = false;

  /// The [EncoderRunRepository.id] that the isolate works under.
  int? _run;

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
      _env.semanticSearchTimeout,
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
      onTimeout: () async {
        print('Timeout on close isolate [Encoder]');
        _isolate.kill(priority: Isolate.immediate);
        // A library that is still loading must not look like a crash.
        if (_run case final run?) {
          await _logged(() => EncoderRunRepository.endStuck(_env, run));
        }
      },
    );
  }

  void close() {
    _requests.close();
    _runs.close();
    _commandPort.close();
    _results.close();
    _exit.close();
  }
}

/// Loads the encoder once and serves it until told to stop. Any failure to
/// load ends the isolate, which its owner sees.
Future<void> _runEncoder(_EncoderStart start) async {
  try {
    await _serveEncoder(start);
  } on Object catch (error) {
    print('Encoder failed: $error');
  }
  // Database sessions would keep the isolate alive. Queries still running have
  // been answered by the owner.
  Isolate.exit();
}

Future<void> _serveEncoder(_EncoderStart start) async {
  final run = await EncoderRunRepository.start(start.env);
  if (run == null) {
    print(
      'Encoder stays off: it crashed repeatedly. '
      'Run the semantic_recovery command, then restart the server.',
    );
    return;
  }
  start.runs.send(run.id);
  final QueryEncoderPort encoder;
  try {
    encoder = await start.load(start.env);
  } on Object {
    await _logged(run.end);
    rethrow;
  }
  run.loaded();

  final commands = ReceivePort();
  start.commands.send(commands.sendPort);
  print('Encoder started at ${DateTime.timestamp()}');
  final native = encoder is NativeQueryEncoder ? encoder : null;
  final indexing = native == null
      ? null
      : SearchIndexingCase(
          SearchIndexRepository(
            ServerSession(start.env),
            run.id,
            retryDelay: start.env.searchIndexRetryDelay,
          ),
          _GuardedIndexEncoder(native, run),
          onError: _logError,
        );
  final indexed = indexing?.run();
  await for (final command in commands) {
    // Anything but a query means stop command
    if (command is! (int, String)) break;
    unawaited(
      _answer(
        QueryEncoderPort(
          (query) => run.guard(
            () => encoder.encode(query),
            settled: () => native?.isSettled ?? true,
          ),
        ),
        command,
        start.results,
      ),
    );
  }
  indexing?.stop();
  native?.abandon();
  await indexed;
  // Before the library is closed, which waits for the running call.
  await _logged(run.end);
  native?.close();
  print('Encoder stoped at ${DateTime.timestamp()}');
}

/// Indexing with the run marked. Without the mark nothing is attempted.
final class _GuardedIndexEncoder implements IndexEncoderPort {
  const _GuardedIndexEncoder(this._encoder, this._run);

  final NativeQueryEncoder _encoder;
  final EncoderRunRepository _run;

  @override
  Future<IndexEncoding> encodePassage(String text) =>
      _guard(() => _encoder.encodePassage(text));

  @override
  Future<IndexEncoding> encodeBackground(String text) =>
      _guard(() => _encoder.encodeBackground(text));

  Future<IndexEncoding> _guard(Future<IndexEncoding> Function() encode) async {
    try {
      return await _run.guard(encode, settled: () => _encoder.isSettled);
    } on Object catch (error) {
      _logError(error);
      return const IndexEncodingRefused();
    }
  }
}

Future<void> _logged(Future<void> Function() write) async {
  try {
    await write();
  } on Object catch (error) {
    _logError(error);
  }
}

/// Only the kind of error: its message may quote a source.
void _logError(Object error) => print(
  'Encoder database error: '
  '${error is ServerException ? error.code : error.runtimeType}',
);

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
