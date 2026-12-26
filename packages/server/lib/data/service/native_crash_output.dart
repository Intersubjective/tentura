import 'dart:ffi';

import 'package:ffi/ffi.dart';

const _stderr = 2;
const _writeOnly = 1;
const _rlimitCore = 4;

final class _Limit extends Struct {
  @Uint64()
  external int soft;
  @Uint64()
  external int hard;
}

/// Makes sure that nothing the encoder library is working on gets out when it
/// ends the process: no core file, and nothing that native code writes to
/// stderr. The server itself logs to stdout.
void silenceNativeCrashes() {
  final process = DynamicLibrary.process();
  final setLimit = process
      .lookupFunction<
        Int32 Function(Int32, Pointer<_Limit>),
        int Function(int, Pointer<_Limit>)
      >('setrlimit');
  final open = process
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)
      >('open');
  final duplicate = process
      .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
        'dup2',
      );
  final close = process
      .lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  using((arena) {
    final limit = arena<_Limit>();
    // One byte, not zero: Linux still pipes a core to a handler at zero.
    limit.ref
      ..soft = 1
      ..hard = 1;
    final nowhere = open(
      '/dev/null'.toNativeUtf8(allocator: arena),
      _writeOnly,
    );
    if (setLimit(_rlimitCore, limit) != 0 ||
        nowhere < 0 ||
        duplicate(nowhere, _stderr) != _stderr) {
      throw StateError('Cannot silence crashes of the encoder library');
    }
    close(nowhere);
  });
}
