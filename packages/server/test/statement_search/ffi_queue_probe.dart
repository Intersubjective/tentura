/// Calls the encoder's C ABI from Dart and prints what it saw as JSON.
///
/// Usage: `ffi_queue_probe.dart <scenario> <library>`. It runs in a process of
/// its own: an ABI or lifetime mistake may crash the VM. The layouts repeat
/// native/statement_encoder/tests/support/ffi.rs, the `fixture_` functions
/// come from ffi_test_runtime.rs next to it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

const _ok = 0;
const _notReady = 1;
const _query = 1;
const _dimension = 8;

final class _Config extends Struct {
  @Uint32()
  external int queueCapacity;
  @Uint32()
  external int interactiveReserve;
  @Uint32()
  external int maxTextBytes;
  @Uint32()
  external int maxBatch;
}

final class _Text extends Struct {
  external Pointer<Uint8> data;
  @Size()
  external int length;
}

final class _Vectors extends Struct {
  external Pointer<Float> values;
  @Size()
  external int rows;
  @Size()
  external int dimension;
}

final Pointer<Void> Function(int) _malloc = DynamicLibrary.process()
    .lookupFunction<Pointer<Void> Function(Size), Pointer<Void> Function(int)>(
      'malloc',
    );
final void Function(Pointer<Void>) _free = DynamicLibrary.process()
    .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
      'free',
    );

class _Encoder {
  _Encoder(String path) : _library = DynamicLibrary.open(path);

  final DynamicLibrary _library;

  bool exports(String name) => _library.providesSymbol(name);

  late final int Function() version = _library
      .lookupFunction<Uint32 Function(), int Function()>(
        'statement_encoder_abi_version',
      );
  late final int Function() liveResults = _count(
    'statement_encoder_live_results',
  );
  late final int Function() sessions = _count('fixture_sessions');
  late final int Function() received = _count('fixture_received');
  late final void Function() hold = _switch('fixture_hold');
  late final void Function() resume = _switch('fixture_release');
  late final int Function(int) shutdown = _library
      .lookupFunction<Int32 Function(Uint64), int Function(int)>(
        'statement_encoder_shutdown',
      );
  late final void Function(Pointer<_Vectors>) release = _library
      .lookupFunction<
        Void Function(Pointer<_Vectors>),
        void Function(Pointer<_Vectors>)
      >('statement_encoder_release');
  late final int Function(int, Pointer<_Config>, Pointer<Uint64>) _openFixture =
      _library.lookupFunction<
        Int32 Function(Uint32, Pointer<_Config>, Pointer<Uint64>),
        int Function(int, Pointer<_Config>, Pointer<Uint64>)
      >('fixture_open');
  late final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<_Config>,
    Pointer<Uint64>,
  )
  _openBundle = _library
      .lookupFunction<
        Int32 Function(
          Uint32,
          Pointer<Uint8>,
          Size,
          Pointer<_Config>,
          Pointer<Uint64>,
        ),
        int Function(
          int,
          Pointer<Uint8>,
          int,
          Pointer<_Config>,
          Pointer<Uint64>,
        )
      >('statement_encoder_open');
  late final int Function(int, int, Pointer<_Text>, int, Pointer<Uint64>)
  _enqueue = _library
      .lookupFunction<
        Int32 Function(
          Uint64,
          Uint32,
          Pointer<_Text>,
          Size,
          Pointer<Uint64>,
        ),
        int Function(int, int, Pointer<_Text>, int, Pointer<Uint64>)
      >('statement_encoder_enqueue');
  late final int Function(int, int, Pointer<Pointer<_Vectors>>) _collect =
      _library.lookupFunction<
        Int32 Function(Uint64, Uint64, Pointer<Pointer<_Vectors>>),
        int Function(int, int, Pointer<Pointer<_Vectors>>)
      >('statement_encoder_collect');
  late final void Function(int, Pointer<Uint8>, int, Pointer<Float>) _vector =
      _library.lookupFunction<
        Void Function(Uint32, Pointer<Uint8>, Size, Pointer<Float>),
        void Function(int, Pointer<Uint8>, int, Pointer<Float>)
      >('fixture_vector');

  int Function() _count(String name) =>
      _library.lookupFunction<Size Function(), int Function()>(name);

  void Function() _switch(String name) =>
      _library.lookupFunction<Void Function(), void Function()>(name);

  /// `[status, handle]`, from the bundle in [directory] or the test runtime.
  List<int> open(int version, {String? directory}) {
    final config = _malloc(sizeOf<_Config>()).cast<_Config>();
    config.ref
      ..queueCapacity = 4
      ..interactiveReserve = 1
      ..maxTextBytes = 64
      ..maxBatch = 2;
    final handle = _malloc(8).cast<Uint64>()..value = 0;
    final int status;
    if (directory == null) {
      status = _openFixture(version, config, handle);
    } else {
      final (path, length) = _bytes(directory);
      status = _openBundle(version, path, length, config, handle);
      _free(path.cast());
    }
    final result = [status, handle.value];
    _free(config.cast());
    _free(handle.cast());
    return result;
  }

  (Pointer<Uint8>, int) _bytes(String text) {
    final bytes = utf8.encode(text);
    final data = _malloc(bytes.length + 1).cast<Uint8>();
    data.asTypedList(bytes.length).setAll(0, bytes);
    return (data, bytes.length);
  }

  /// Every buffer is overwritten and freed as soon as the call returns.
  int enqueue(int handle, String text) {
    final (data, length) = _bytes(text);
    final texts = _malloc(sizeOf<_Text>()).cast<_Text>();
    texts.ref
      ..data = data
      ..length = length;
    final request = _malloc(8).cast<Uint64>()..value = 0;
    final status = _enqueue(handle, _query, texts, 1, request);
    data.asTypedList(length).fillRange(0, length, 0x23);
    texts.ref
      ..data = nullptr
      ..length = 0;
    final id = request.value;
    _free(data.cast());
    _free(texts.cast());
    _free(request.cast());
    if (status != _ok) throw StateError('enqueue returned $status');
    return id;
  }

  /// Polls the way a Dart isolate has to: it never blocks in native code.
  Future<Pointer<_Vectors>> collect(int handle, int request) async {
    final slot = _malloc(8).cast<Pointer<_Vectors>>()..value = nullptr;
    final timer = Stopwatch()..start();
    var status = _collect(handle, request, slot);
    while (status == _notReady && timer.elapsed.inSeconds < 20) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      status = _collect(handle, request, slot);
    }
    final result = slot.value;
    _free(slot.cast());
    if (status != _ok) throw StateError('collect returned $status');
    return result;
  }

  List<double> read(Pointer<_Vectors> result) => List.of(
    result.ref.values.asTypedList(result.ref.rows * result.ref.dimension),
  );

  Future<List<double>> encode(int handle, String text) async {
    final result = await collect(handle, enqueue(handle, text));
    final vector = read(result);
    release(result);
    return vector;
  }

  /// What the test runtime is defined to return for [text].
  List<double> expected(String text) {
    final (data, length) = _bytes(text);
    final values = _malloc(4 * _dimension).cast<Float>();
    _vector(_query, data, length, values);
    final vector = Float32List.fromList(values.asTypedList(_dimension));
    _free(data.cast());
    _free(values.cast());
    return vector;
  }

  Future<void> awaitReceived(int count) async {
    final timer = Stopwatch()..start();
    while (received() < count) {
      if (timer.elapsed.inSeconds >= 20) {
        throw StateError('The runtime never received request $count');
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }
}

/// The library as it is shipped, without a model.
Map<String, Object?> _shipped(_Encoder encoder) {
  final version = encoder.version();
  final absent = '${Directory.systemTemp.path}/absent encoder bundle';
  return {
    'version': version,
    'lower': encoder.open(version - 1, directory: absent),
    'higher': encoder.open(version + 1, directory: absent),
    'missingBundle': encoder.open(version, directory: absent),
    'fixtures': [
      for (final name in [
        'fixture_open',
        'fixture_hold',
        'fixture_release',
        'fixture_sessions',
        'fixture_received',
        'fixture_vector',
      ])
        if (encoder.exports(name)) name,
    ],
  };
}

Future<Map<String, Object?>> _versions(_Encoder encoder) async {
  final version = encoder.version();
  final lower = encoder.open(version - 1);
  final higher = encoder.open(version + 1);
  final sessions = encoder.sessions();
  final [status, handle] = encoder.open(version);
  return {
    'lower': lower,
    'higher': higher,
    'sessionsAfterMismatch': sessions,
    'status': status,
    'hasHandle': handle != 0,
    'vector': await encoder.encode(handle, 'usable'),
    'expected': encoder.expected('usable'),
    'shutdown': encoder.shutdown(handle),
  };
}

Future<Map<String, Object?>> _memory(_Encoder encoder) async {
  final handle = encoder.open(encoder.version())[1];
  encoder.hold();
  final running = encoder.enqueue(handle, 'running');
  await encoder.awaitReceived(1);
  final request = encoder.enqueue(handle, 'original text');
  encoder.resume();
  encoder.release(await encoder.collect(handle, running));
  final held = await encoder.collect(handle, request);
  final first = encoder.read(held);
  for (var i = 0; i < 20; i++) {
    await encoder.encode(handle, 'later $i');
  }
  final afterLaterRequests = encoder.read(held);
  final whileHeld = encoder.liveResults();
  encoder
    ..release(held)
    ..release(nullptr);
  return {
    'expected': encoder.expected('original text'),
    'first': first,
    'afterLaterRequests': afterLaterRequests,
    'liveWhileHeld': whileHeld,
    'liveAfterRelease': encoder.liveResults(),
    'shutdown': encoder.shutdown(handle),
  };
}

typedef _Client = ({String library, int handle, SendPort port});

Future<void> _abandonedClient(_Client client) async {
  final encoder = _Encoder(client.library);
  final request = encoder.enqueue(client.handle, 'abandoned');
  client.port.send(request);
  await encoder.collect(client.handle, request);
  client.port.send('The killed isolate collected a result');
}

Future<void> _secondClient(_Client client) async {
  final encoder = _Encoder(client.library);
  final vector = await encoder.encode(client.handle, 'second');
  client.port.send({
    'vector': vector,
    'expected': encoder.expected('second'),
    'shutdown': encoder.shutdown(client.handle),
  });
}

Future<Map<String, Object?>> _killedIsolate(
  _Encoder encoder,
  String library,
) async {
  final handle = encoder.open(encoder.version())[1];
  encoder.hold();
  final messages = <Object?>[];
  final port = ReceivePort()..listen(messages.add);
  final exit = ReceivePort();
  final isolate = await Isolate.spawn(_abandonedClient, (
    library: library,
    handle: handle,
    port: port.sendPort,
  ), onExit: exit.sendPort);
  await encoder.awaitReceived(1);
  isolate.kill(priority: Isolate.immediate);
  await exit.first.timeout(const Duration(seconds: 20));
  port.close();
  final collected = messages.whereType<String>().toList();
  // The runtime finishes work whose requester no longer exists.
  encoder.resume();

  final second = ReceivePort();
  await Isolate.spawn(_secondClient, (
    library: library,
    handle: handle,
    port: second.sendPort,
  ), onError: second.sendPort);
  final answer = await second.first.timeout(const Duration(seconds: 30));
  if (answer is! Map) throw StateError('The second isolate failed: $answer');
  return {
    ...answer.cast<String, Object?>(),
    'collectedByKilledIsolate': collected,
    'sessions': encoder.sessions(),
    'live': encoder.liveResults(),
  };
}

Future<void> main(List<String> arguments) async {
  final [scenario, library] = arguments;
  final encoder = _Encoder(library);
  final report = switch (scenario) {
    'shipped' => _shipped(encoder),
    'versions' => await _versions(encoder),
    'memory' => await _memory(encoder),
    'killed-isolate' => await _killedIsolate(encoder, library),
    _ => throw ArgumentError.value(scenario, 'scenario'),
  };
  stdout.writeln(jsonEncode(report));
}
