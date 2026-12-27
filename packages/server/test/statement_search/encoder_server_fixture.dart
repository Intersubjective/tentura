/// Starts `encoder_server_probe.dart` and talks to it, for tests of the
/// encoder as the workers of a running server see it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import 'encoder_server_probe.dart' show probedWorkers;

export 'encoder_server_probe.dart' show probedWorkers;

/// A hang guard for each wait, not a latency contract.
const _patience = Duration(seconds: 60);
const webWorkers = ['Worker #0', 'Worker #1'];

/// Longer than any test waits, so an answer never comes from the deadline.
const noDeadline = {'SEMANTIC_SEARCH_TIMEOUT_MS': '3600000'};
const shortDeadline = {'SEMANTIC_SEARCH_TIMEOUT_MS': '300'};

final isUnavailable = equals({'unavailable': true});
Matcher isVector(List<double> vector) => equals({'vector': vector});

Future<T> eventually<T extends Object>(
  FutureOr<T?> Function() read,
  String Function() failure,
) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < _patience) {
    if (await read() case final value?) return value;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail(failure());
}

/// A database whose graph counts as loaded: MeritRank is shared.
Future<void> prepareServerDatabase(Connection writer) async {
  await writer.execute('''
UPDATE public.trust_cutover_state
SET status = 'done', ban_walls_at = now()
WHERE id = 1
''');
  await writer.execute('''
CREATE OR REPLACE FUNCTION public.meritrank_init() RETURNS integer
LANGUAGE sql STABLE AS 'SELECT 0'
''');
}

/// Puts `encoder_library_stub.c` in front of the shared library [behind].
String buildEncoderStub(String behind, Directory into) {
  final library = File(behind);
  final stub = '${into.path}/libencoder_stub.so';
  final build = Process.runSync('cc', [
    '-shared',
    '-fPIC',
    '-Wall',
    '-Werror',
    '-o',
    stub,
    'test/statement_search/encoder_library_stub.c',
    '-Wl,--no-as-needed',
    '-L${library.parent.path}',
    '-l:${library.uri.pathSegments.last}',
    '-ldl',
    // The ONNX runtime is staged in the profile directory.
    '-Wl,--disable-new-dtags',
    '-Wl,-rpath,${library.parent.path}:${library.parent.parent.path}',
  ]);
  expect(build.exitCode, 0, reason: '${build.stderr}');
  return stub;
}

final class EncoderServer {
  EncoderServer._(this.process, this._directory, this._library) {
    _drained = Future.wait([
      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach(_readLine),
      process.stderr.transform(utf8.decoder).forEach(_output.write),
    ]);
  }

  final Process process;
  final Directory _directory;
  final String? _library;
  final _output = StringBuffer();
  final _ports = <String, int>{};
  final _stopped = <String>{};
  var _taskWorkerStarted = false;

  /// Never repeated: servers that follow each other share their answer files.
  static var _lastId = 0;
  late final Future<void> _drained;

  String get output => _output.toString();

  static final _listening = RegExp(
    r'^(Worker #\d) web server listen \[127\.0\.0\.1:(\d+)\]',
  );
  static final _stopping = RegExp('^(.+) stoped at ');

  void _readLine(String line) {
    _output.writeln(line);
    if (_listening.firstMatch(line) case final match?) {
      _ports[match.group(1)!] = int.parse(match.group(2)!);
    }
    if (_stopping.firstMatch(line) case final match?) {
      _stopped.add(match.group(1)!);
    }
    _taskWorkerStarted |= line.startsWith('Task worker started at ');
  }

  /// Runs [command] with two web workers and the task worker, and returns
  /// when all three serve and the server can be stopped.
  static Future<EncoderServer> start(
    List<String> command,
    DisposablePgTarget target, {
    Map<String, String> settings = const {},
    String? library,
    List<String> switches = const [],
  }) async {
    final directory = await Directory.systemTemp.createTemp('encoder_server_');
    addTearDown(() => directory.delete(recursive: true));
    final server = await launch(
      command,
      target,
      directory: directory,
      settings: settings,
      library: library,
      switches: switches,
    );
    await server.awaitServing();
    return server;
  }

  /// Starts the process and returns at once: it may end before it serves.
  /// Servers that share [directory] share its switches and events.
  static Future<EncoderServer> launch(
    List<String> command,
    DisposablePgTarget target, {
    required Directory directory,
    Map<String, String> settings = const {},
    String? library,
    List<String> switches = const [],
    String? workingDirectory,
  }) async {
    for (final name in switches) {
      File('${directory.path}/$name').createSync();
    }
    final database = target.databaseEnv;
    final process = await Process.start(
      command.first,
      command.sublist(1),
      workingDirectory: workingDirectory,
      includeParentEnvironment: false,
      environment: {
        'PROBE_DIR': directory.path,
        'ENVIRONMENT': 'dev',
        'LOG_LEVEL': 'ALL',
        'PRINT_ENV': 'true',
        'SERVER_NAME': 'http://127.0.0.1',
        'IMAGE_SERVER': 'http://127.0.0.1',
        'HOST': '127.0.0.1',
        // Each web worker gets, and reports, a port of its own.
        'PORT': '0',
        'WORKERS_COUNT': '${webWorkers.length}',
        'TASK_DELAY': '3600',
        'ORT_DISABLE_TELEMETRY': '1',
        'POSTGRES_HOST': database.pgHost,
        'POSTGRES_PORT': '${database.pgPort}',
        'POSTGRES_DBNAME': database.pgDatabase,
        'POSTGRES_USERNAME': database.pgUsername,
        'POSTGRES_PASSWORD': database.pgPassword,
        'TENTURA_ENCODER_LIBRARY': ?library,
        ...settings,
      },
    );
    final server = EncoderServer._(process, directory, library);
    addTearDown(() async {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
      await server._drained;
    });
    return server;
  }

  Future<void> awaitServing() async {
    int? exited;
    unawaited(process.exitCode.then((code) => exited = code));
    await eventually(
      () {
        if (exited != null) {
          fail('The server exited with $exited.\n$output');
        }
        final serving =
            _ports.length == webWorkers.length &&
            _taskWorkerStarted &&
            _handlesSigterm;
        return serving ? true : null;
      },
      () => 'The workers never started.\n$output',
    );
  }

  bool get _handlesSigterm {
    final status = File('/proc/${process.pid}/status').readAsStringSync();
    final caught = RegExp(
      r'^SigCgt:\s+(\w+)$',
      multiLine: true,
    ).firstMatch(status)!.group(1)!;
    final sigterm = 1 << (ProcessSignal.sigterm.signalNumber - 1);
    return int.parse(caught, radix: 16) & sigterm != 0;
  }

  void switchOn(String name) => File('${_directory.path}/$name').createSync();
  void switchOff(String name) => File('${_directory.path}/$name').deleteSync();

  /// What happened to the encoder behind the server, in order.
  List<String> get events {
    final file = File('${_directory.path}/events');
    return file.existsSync() ? file.readAsLinesSync() : [];
  }

  int count(String event) => events.where((seen) => seen == event).length;

  Future<void> awaitEvent(String event) => eventually(
    () => count(event) > 0 ? true : null,
    () => 'The encoder never reported "$event".\n$output',
  );

  int _send(Map<String, Object?> command) {
    final id = ++_lastId;
    process.stdin.writeln(jsonEncode({'id': id, ...command}));
    return id;
  }

  Map<int, Map<String, Object?>> _answersTo(int id) {
    return {
      for (final file in _directory.listSync().whereType<File>())
        if (file.path.endsWith('.answers'))
          for (final line in _completeLines(file))
            if (jsonDecode(line) as Map<String, Object?> case final answer
                when answer['id'] == id)
              answer['index']! as int: answer
                ..remove('id')
                ..remove('index'),
    };
  }

  /// Without the last line while it is still on its way.
  static List<String> _completeLines(File file) {
    final text = file.readAsStringSync();
    return const LineSplitter().convert(
      text.substring(0, text.lastIndexOf('\n') + 1),
    );
  }

  Future<List<Map<String, Object?>>> _collect(int id, int count) => eventually(
    () {
      final answers = _answersTo(id);
      return answers.length < count
          ? null
          : [for (var i = 0; i < count; i++) answers[i]!];
    },
    () =>
        'Got ${_answersTo(id).length} of $count answers.\n'
        'Encoder: $events\n$output',
  );

  /// Sends [texts] at the same time to the encoder port of [worker].
  EncoderQuestion ask(String worker, List<String> texts) => EncoderQuestion._(
    this,
    _send({'worker': worker, 'texts': texts}),
    texts.length,
  );

  Future<Map<String, Object?>> encode(String worker, String text) async =>
      (await ask(worker, [text]).answers).single;

  /// Calls a counter or switch of the native test runtime.
  Future<Object?> native(String name, {String? text}) async {
    final answers = await _collect(
      _send({'native': name, 'library': _library, 'text': text}),
      1,
    );
    return answers.single['value'];
  }

  Future<List<double>> fixtureVector(String text) async =>
      ((await native('fixture_vector', text: text))! as List<Object?>)
          .cast<double>();

  Future<({int status, String body})> get(
    String worker,
    String path, {
    String? bearer,
  }) => _http('GET', worker, path, bearer: bearer);

  Future<({int status, String body})> post(
    String worker,
    String path,
    Object? body, {
    String? bearer,
  }) => _http('POST', worker, path, bearer: bearer, body: jsonEncode(body));

  Future<({int status, String body})> _http(
    String method,
    String worker,
    String path, {
    String? bearer,
    String? body,
  }) async {
    final client = HttpClient();
    try {
      final request = await client.open(
        method,
        '127.0.0.1',
        _ports[worker]!,
        path,
      );
      if (bearer != null) {
        request.headers.set('authorization', 'Bearer $bearer');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(body);
      }
      final response = await request.close();
      final answer = await utf8.decoder.bind(response).join();
      return (status: response.statusCode, body: answer);
    } finally {
      client.close(force: true);
    }
  }

  /// `semantic.state` of a health answer that is otherwise as it always was.
  Future<Object?> semanticState(String worker) async {
    final response = await get(worker, '/health').timeout(_patience);
    expect(response.status, 200, reason: output);
    final health = jsonDecode(response.body) as Map<String, Object?>;
    expect(health['status'], 'ok');
    expect(health['meritrank'], isA<Map<String, Object?>>());
    expect(health['meritrank'], contains('available'));
    final semantic = health['semantic'];
    expect(semantic, isA<Map<String, Object?>>(), reason: response.body);
    return (semantic! as Map<String, Object?>)['state'];
  }

  Future<void> awaitState(String state) async {
    for (final worker in webWorkers) {
      Object? last;
      await eventually(
        () async {
          last = await semanticState(worker);
          return last == state ? true : null;
        },
        () => '$worker stayed $last instead of $state.\n$output',
      );
    }
  }

  Future<Map<String, Object?>> _vmService(
    String method, [
    Map<String, Object?> parameters = const {},
  ]) async {
    final uri = Uri.parse(
      File('${_directory.path}/vm-service').readAsStringSync(),
    );
    final socket = await WebSocket.connect(
      '${uri.replace(scheme: 'ws', path: '${uri.path}ws')}',
    );
    try {
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': '1',
          'method': method,
          'params': parameters,
        }),
      );
      final response =
          jsonDecode(await socket.first.timeout(_patience) as String)
              as Map<String, Object?>;
      expect(response['error'], isNull, reason: '$response');
      return response['result']! as Map<String, Object?>;
    } finally {
      await socket.close();
    }
  }

  /// Isolates other than the main one and the workers, by VM service ID. The
  /// server starts no others, so with search by meaning off there are none.
  Future<List<String>> encoderIsolates() async {
    final vm = await _vmService('getVM');
    final isolates = (vm['isolates']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final names = [for (final isolate in isolates) isolate['name']];
    expect(names, containsAll(['main', ...probedWorkers]));
    return [
      for (final isolate in isolates)
        if (!['main', ...probedWorkers].contains(isolate['name']))
          isolate['id']! as String,
    ];
  }

  Future<void> killIsolate(String id) => _vmService('kill', {'isolateId': id});

  /// Files mapped into the server, which include every opened library.
  String get mappedFiles =>
      File('/proc/${process.pid}/maps').readAsStringSync();

  /// The exit code of a process that ends by itself, negative for a signal.
  Future<int> get ended async {
    final code = await process.exitCode.timeout(
      _patience ~/ 2,
      onTimeout: () => fail('The server did not end.\n$output'),
    );
    await _drained;
    return code;
  }

  void terminate() => expect(process.kill(), isTrue);

  /// Waits for an orderly end after [terminate].
  ///
  /// A stop line once missing here was lost by the server's shutdown, not by
  /// this check: workers acknowledged the stop before they wrote the line, so
  /// the process could exit first. They now write it before acknowledging.
  Future<void> expectCleanExit() async {
    final code = await process.exitCode.timeout(
      _patience,
      onTimeout: () => fail('The server did not exit.\n$output'),
    );
    await _drained;
    expect(code, 0, reason: output);
    expect(_stopped, containsAll(probedWorkers), reason: output);
    for (final port in _ports.values) {
      await expectLater(
        Socket.connect('127.0.0.1', port),
        throwsA(isA<SocketException>()),
      );
    }
  }
}

final class EncoderQuestion {
  EncoderQuestion._(this._server, this._id, this._count);

  final EncoderServer _server;
  final int _id;
  final int _count;

  Future<List<Map<String, Object?>>> get answers =>
      _server._collect(_id, _count);

  bool get isPending => _server._answersTo(_id).length < _count;
}
