/// The real server with a probe inside each worker isolate.
///
/// It runs in a process of its own, as a kernel or an AOT executable. Its
/// parent, `encoder_server_fixture.dart`, writes one JSON command per line to
/// stdin. The named worker then uses its own [QueryEncoderPort], and appends
/// what it got to its `.answers` file in `PROBE_DIR`: synchronously, so that an
/// answer given during shutdown is not lost, and not to stdout, which must stay
/// free of query content.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:tentura_server/app/app.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/env.dart';

const probedWorkers = ['Worker #0', 'Worker #1', 'Task worker'];

final probeDirectory = Platform.environment['PROBE_DIR']!;

typedef _Question = ({int id, List<String> texts});

/// Every worker configures its dependencies for `env.environment`, so reading
/// it is where the probe gets into the isolate.
final class _ProbeEnv extends Env {
  _ProbeEnv(this._registry)
    : super(
        environment: resolveServerEnvironment(
          Platform.environment['ENVIRONMENT'],
        ),
      );

  final SendPort _registry;

  @override
  String get environment {
    _attachProbe(_registry);
    return super.environment;
  }
}

var _attached = false;

void _attachProbe(SendPort registry) {
  final name = Isolate.current.debugName;
  if (_attached || !probedWorkers.contains(name)) return;
  _attached = true;
  final questions = RawReceivePort((Object? message) {
    final question = message! as _Question;
    for (final (index, text) in question.texts.indexed) {
      unawaited(_answer(question.id, index, text));
    }
  })..keepIsolateAlive = false;
  registry.send((name!, questions.sendPort));
}

Future<void> _answer(int id, int index, String text) async {
  Map<String, Object?> answer;
  try {
    answer = switch (await getIt<QueryEncoderPort>().encode(text)) {
      QueryEncoded(:final vector) => {'vector': vector},
      QueryEncodingUnavailable() => {'unavailable': true},
    };
  } on Object catch (error) {
    answer = {'error': '$error'};
  }
  _report({'id': id, 'index': index, ...answer});
}

/// One file per isolate: Dart does not append atomically.
final _answers = File('$probeDirectory/${Isolate.current.debugName}.answers');

void _report(Map<String, Object?> answer) => _answers.writeAsStringSync(
  '${jsonEncode(answer)}\n',
  mode: FileMode.append,
  flush: true,
);

/// Calls one of the switches or counters of the native test runtime.
Object? _native(String library, String name, String? text) {
  final native = DynamicLibrary.open(library);
  if (text != null) return _fixtureVector(native, text);
  if (name == 'fixture_hold' || name == 'fixture_release') {
    native.lookupFunction<Void Function(), void Function()>(name)();
    return null;
  }
  return native.lookupFunction<Size Function(), int Function()>(name)();
}

/// What the native test runtime is defined to return for the query [text].
List<double> _fixtureVector(DynamicLibrary native, String text) {
  const dimension = 8;
  final process = DynamicLibrary.process();
  final malloc = process
      .lookupFunction<
        Pointer<Void> Function(Size),
        Pointer<Void> Function(int)
      >(
        'malloc',
      );
  final free = process
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  final bytes = utf8.encode(text);
  final data = malloc(bytes.length + 1).cast<Uint8>();
  data.asTypedList(bytes.length).setAll(0, bytes);
  final values = malloc(4 * dimension).cast<Float>();
  native.lookupFunction<
    Void Function(Uint32, Pointer<Uint8>, Size, Pointer<Float>),
    void Function(int, Pointer<Uint8>, int, Pointer<Float>)
  >('fixture_vector')(1, data, bytes.length, values);
  final vector = List<double>.of(values.asTypedList(dimension));
  free(data.cast());
  free(values.cast());
  return vector;
}

Future<void> runServerProbe(Future<void> Function(Env env) serve) async {
  final service = await Service.controlWebServer(
    enable: true,
    silenceOutput: true,
  );
  // An AOT executable has no VM service.
  if (service.serverUri case final uri?) {
    File('$probeDirectory/vm-service').writeAsStringSync('$uri', flush: true);
  }
  final workers = <String, SendPort>{};
  final registry = ReceivePort()
    ..listen((message) {
      final (name, port) = message as (String, SendPort);
      workers[name] = port;
    });
  stdin.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
    final command = jsonDecode(line) as Map<String, Object?>;
    final id = command['id']! as int;
    if (command['native'] case final String name) {
      final value = _native(
        command['library']! as String,
        name,
        command['text'] as String?,
      );
      _report({'id': id, 'index': 0, 'value': value});
    } else {
      workers[command['worker']]!.send((
        id: id,
        texts: (command['texts']! as List<Object?>).cast<String>(),
      ));
    }
  });
  await serve(_ProbeEnv(registry.sendPort));
  exit(0);
}

Future<void> main() => runServerProbe((env) => App().run(env));
