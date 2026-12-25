import 'dart:convert';
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'package:tentura_server/data/service/native_crash_output.dart';
import 'package:tentura_server/domain/port/index_encoder_port.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/env.dart';

// The C ABI of native/statement_encoder/src/ffi.rs, version [_abiVersion].
const _abiVersion = 1;
const _ok = 0;
const _notReady = 1;
const _invalidArgument = 6;
const _internalError = 8;

enum _Kind {
  query(1),
  passage(2);

  const _Kind(this.code);

  final int code;
}

/// Requests that may wait in the library, and how many of those places are
/// kept for queries when indexing uses the encoder too.
const _queueCapacity = 32;
const _interactiveReserve = 16;

/// Far above the model's 256-token limit, so only absurd input is refused.
const _maxTextBytes = 16 * 1024;
const _maxBatch = 8;

const _pollInterval = Duration(milliseconds: 2);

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

/// The functions of one opened library.
final class _Library {
  _Library(DynamicLibrary library)
    : abiVersion = library.lookupFunction<Uint32 Function(), int Function()>(
        'statement_encoder_abi_version',
      ),
      open = library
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
          >('statement_encoder_open'),
      enqueue = library
          .lookupFunction<
            Int32 Function(
              Uint64,
              Uint32,
              Pointer<_Text>,
              Size,
              Pointer<Uint64>,
            ),
            int Function(int, int, Pointer<_Text>, int, Pointer<Uint64>)
          >('statement_encoder_enqueue'),
      collect = library
          .lookupFunction<
            Int32 Function(Uint64, Uint64, Pointer<Pointer<_Vectors>>),
            int Function(int, int, Pointer<Pointer<_Vectors>>)
          >('statement_encoder_collect'),
      cancel = library
          .lookupFunction<
            Int32 Function(Uint64, Uint64),
            int Function(int, int)
          >(
            'statement_encoder_cancel',
          ),
      release = library
          .lookupFunction<
            Void Function(Pointer<_Vectors>),
            void Function(Pointer<_Vectors>)
          >('statement_encoder_release'),
      shutdown = library
          .lookupFunction<Int32 Function(Uint64), int Function(int)>(
            'statement_encoder_shutdown',
          );

  final int Function() abiVersion;
  final int Function(
    int,
    Pointer<Uint8>,
    int,
    Pointer<_Config>,
    Pointer<Uint64>,
  )
  open;
  final int Function(int, int, Pointer<_Text>, int, Pointer<Uint64>) enqueue;
  final int Function(int, int, Pointer<Pointer<_Vectors>>) collect;
  final int Function(int, int) cancel;
  final void Function(Pointer<_Vectors>) release;
  final int Function(int) shutdown;
}

/// One model session in the native library.
///
/// Loading blocks the calling isolate until the model is ready, so it belongs
/// in an isolate of its own. The other calls return at once.
final class NativeQueryEncoder extends QueryEncoderPort
    implements IndexEncoderPort {
  NativeQueryEncoder._(this._session, Duration timeout)
    : super(
        (query) async => switch (await _session.encode(
          _Kind.query,
          query,
          timeout: timeout,
        )) {
          IndexEncoded(:final vector) => QueryEncoded(vector),
          _ => const QueryEncodingUnavailable(),
        },
      );

  final _Session _session;

  /// Loads the configured library and model bundle, or throws.
  static Future<QueryEncoderPort> load(Env env) async {
    final library = env.encoderLibrary;
    final bundle = env.encoderDirectory;
    if (library.isEmpty || bundle.isEmpty) {
      throw StateError(
        'TENTURA_ENCODER_LIBRARY and TENTURA_ENCODER_DIR must both be set',
      );
    }
    silenceNativeCrashes();
    return NativeQueryEncoder._(
      _Session.open(
        _Library(DynamicLibrary.open(library)),
        bundle,
      ),
      env.semanticSearchTimeout,
    );
  }

  @override
  Future<IndexEncoding> encodePassage(String text) =>
      _session.encode(_Kind.passage, text);

  @override
  Future<IndexEncoding> encodeBackground(String text) =>
      _session.encode(_Kind.query, text);

  /// Whether the library is idle when nobody waits for it.
  bool get isSettled => _session.lastAbandoned == null;

  /// Lets nobody wait any longer; what waits now is refused.
  void abandon() => _session.isAbandoned = true;

  /// Finishes the running request and joins the library's thread.
  void close() => _session.close();
}

final class _Session {
  _Session._(this._library, this._handle);

  factory _Session.open(_Library library, String bundle) {
    final version = library.abiVersion();
    if (version != _abiVersion) {
      throw StateError(
        'The encoder library has ABI version $version, not $_abiVersion',
      );
    }
    return using((arena) {
      final (directory, length) = _utf8(arena, bundle);
      final config = arena<_Config>();
      config.ref
        ..queueCapacity = _queueCapacity
        ..interactiveReserve = _interactiveReserve
        ..maxTextBytes = _maxTextBytes
        ..maxBatch = _maxBatch;
      final handle = arena<Uint64>();
      final status = library.open(version, directory, length, config, handle);
      if (status != _ok) {
        throw StateError('The encoder library refused to open: $status');
      }
      return _Session._(library, handle.value);
    });
  }

  final _Library _library;
  final int _handle;

  bool isAbandoned = false;

  /// The newest request that nobody waits for any more though it may still be
  /// running. The library runs one request at a time, so the end of a newer one
  /// shows that it is not.
  int? lastAbandoned;

  /// After [timeout] nobody waits for a result, and the library may drop it.
  Future<IndexEncoding> encode(
    _Kind kind,
    String content, {
    Duration? timeout,
  }) async {
    final (accepted, request) = _enqueue(kind, content);
    if (accepted != _ok) return _notEncoded(accepted);
    final waited = Stopwatch()..start();
    while (true) {
      final (status, vector) = _collect(request);
      if (status != _notReady) {
        if (lastAbandoned case final abandoned? when request > abandoned) {
          lastAbandoned = null;
        }
        return vector == null ? _notEncoded(status) : IndexEncoded(vector);
      }
      if (isAbandoned || (timeout != null && waited.elapsed >= timeout)) {
        // A cancelled request keeps its ID until it is collected.
        _library.cancel(_handle, request);
        _collect(request);
        lastAbandoned = max(lastAbandoned ?? 0, request);
        return const IndexEncodingRefused();
      }
      await Future<void>.delayed(_pollInterval);
    }
  }

  static IndexEncoding _notEncoded(int status) => switch (status) {
    _invalidArgument || _internalError => const IndexEncodingFailed(),
    _ => const IndexEncodingRefused(),
  };

  /// The status, and the request ID if that is [_ok].
  (int, int) _enqueue(_Kind kind, String content) => using((arena) {
    final (data, length) = _utf8(arena, content);
    final text = arena<_Text>();
    text.ref
      ..data = data
      ..length = length;
    final request = arena<Uint64>();
    final status = _library.enqueue(_handle, kind.code, text, 1, request);
    return (status, request.value);
  });

  /// The vector is copied, so nothing of the library's memory gets out.
  (int, Float32List?) _collect(int request) => using((arena) {
    final result = arena<Pointer<_Vectors>>();
    final status = _library.collect(_handle, request, result);
    if (status != _ok) return (status, null);
    final vectors = result.value;
    final vector = Float32List.fromList(
      vectors.ref.values.asTypedList(vectors.ref.dimension),
    );
    _library.release(vectors);
    return (status, vector);
  });

  void close() {
    final status = _library.shutdown(_handle);
    if (status != _ok) {
      throw StateError('The encoder library failed to shut down: $status');
    }
  }

  static (Pointer<Uint8>, int) _utf8(Arena arena, String text) {
    final bytes = utf8.encode(text);
    final data = arena<Uint8>(bytes.length);
    data.asTypedList(bytes.length).setAll(0, bytes);
    return (data, bytes.length);
  }
}
