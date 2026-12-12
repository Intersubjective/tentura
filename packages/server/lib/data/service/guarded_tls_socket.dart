import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Presents a raw TLS connection to HttpClient while the dialer retains the
/// underlying TCP socket and can close it during the TLS handshake.
final class GuardedTlsSocket extends Stream<Uint8List> implements Socket {
  GuardedTlsSocket(this._socket, this._closeTcp) {
    _socket.readEventsEnabled = false;
    _socket.writeEventsEnabled = false;
    _input
      ..onListen = _resumeReads
      ..onPause = _pauseReads
      ..onResume = _resumeReads
      ..onCancel = _pauseReads;
    _socket.listen(
      _onEvent,
      onError: (Object error, StackTrace stack) {
        _finishWrite();
        if (!_input.isClosed) _input.addError(error, stack);
      },
      onDone: () {
        _finishWrite();
        unawaited(_input.close());
      },
    );
  }

  final RawSecureSocket _socket;
  final Future<void> Function() _closeTcp;
  final _input = StreamController<Uint8List>(sync: true);
  late final _output = IOSink(_SocketWriter(_write, _socket.close));
  Completer<void>? _writable;
  var _closed = false;

  void _resumeReads() => _socket.readEventsEnabled = true;

  void _pauseReads() => _socket.readEventsEnabled = false;

  void _finishWrite() {
    _closed = true;
    final writable = _writable;
    _writable = null;
    writable?.complete();
  }

  void _onEvent(RawSocketEvent event) {
    switch (event) {
      case RawSocketEvent.read:
        final bytes = _socket.read();
        if (bytes != null) _input.add(bytes);
      case RawSocketEvent.write:
        final writable = _writable;
        _writable = null;
        writable?.complete();
      case RawSocketEvent.readClosed:
        unawaited(_input.close());
      case RawSocketEvent.closed:
        _finishWrite();
    }
  }

  Future<void> _write(List<int> bytes) async {
    var offset = 0;
    while (offset < bytes.length) {
      if (_closed) throw const SocketException('TLS socket closed');
      offset += _socket.write(bytes, offset);
      if (offset < bytes.length) {
        final writable = Completer<void>();
        _writable = writable;
        _socket.writeEventsEnabled = true;
        await writable.future;
      }
    }
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _input.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  InternetAddress get address => _socket.address;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
  @override
  int get port => _socket.port;
  @override
  int get remotePort => _socket.remotePort;
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);

  @override
  void destroy() {
    _finishWrite();
    unawaited(_closeTcp());
  }

  @override
  Encoding get encoding => _output.encoding;
  @override
  set encoding(Encoding value) => _output.encoding = value;
  @override
  void add(List<int> data) => _output.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _output.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _output.addStream(stream);
  @override
  void write(Object? object) => _output.write(object);
  @override
  void writeln([Object? object = '']) => _output.writeln(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _output.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _output.writeCharCode(charCode);
  @override
  Future<void> flush() => _output.flush();
  @override
  Future<void> close() => _output.close();
  @override
  Future<void> get done => _output.done;
}

final class _SocketWriter implements StreamConsumer<List<int>> {
  _SocketWriter(this.write, this.closeSocket);

  final Future<void> Function(List<int>) write;
  final Future<void> Function() closeSocket;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final bytes in stream) {
      await write(bytes);
    }
  }

  @override
  Future<void> close() => closeSocket();
}
