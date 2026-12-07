import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'guarded_tls_socket.dart';

enum FetchRefusalReason { address, scheme, redirect, size, timeout }

final class FetchRefusal implements Exception {
  const FetchRefusal(this.reason);

  final FetchRefusalReason reason;

  @override
  String toString() => 'Guarded fetch refused: ${reason.name}';
}

typedef GuardedTcpDial =
    Future<ConnectionTask<RawSocket>> Function(
      InternetAddress address,
      int port,
    );

typedef GuardedFetchDocument = ({
  Uint8List bytes,
  Uri url,
  List<String> cacheControl,
  List<String> age,
});

/// Fetches untrusted HTTPS URLs. Default instances share one admission limit.
final class GuardedFetcher {
  GuardedFetcher({
    Future<List<InternetAddress>> Function(String)? resolve,
    GuardedTcpDial? connectTcp,
    this._tlsContext,
    int? maxConcurrent,
    this._totalTimeout = const Duration(seconds: 5),
  }) : _resolve = resolve ?? InternetAddress.lookup,
       _connectTcp = connectTcp ?? RawSocket.startConnect,
       _slots = maxConcurrent == null
           ? _sharedSlots
           : _FetchSlots(maxConcurrent);

  static final _sharedSlots = _FetchSlots(8);
  static const _maxRedirects = 3;

  final Future<List<InternetAddress>> Function(String) _resolve;
  final GuardedTcpDial _connectTcp;
  final SecurityContext? _tlsContext;
  final _FetchSlots _slots;
  final Duration _totalTimeout;

  Future<Uint8List> fetch(Uri url, {required int byteCap}) async =>
      (await fetchDocument(url, byteCap: byteCap)).bytes;

  Future<GuardedFetchDocument> fetchDocument(
    Uri url, {
    required int byteCap,
  }) async {
    RangeError.checkNotNegative(byteCap, 'byteCap');
    _validateUrl(url);
    final slot = _slots.acquire();
    final operation = _FetchOperation();
    try {
      return await (() async {
        await slot.future;
        operation.checkOpen();
        return _fetch(url, byteCap, operation);
      })().timeout(
        _totalTimeout,
        onTimeout: () => throw const FetchRefusal(FetchRefusalReason.timeout),
      );
    } finally {
      operation.close();
      _slots.release(slot);
    }
  }

  Future<GuardedFetchDocument> _fetch(
    Uri url,
    int byteCap,
    _FetchOperation operation,
  ) async {
    var target = url;
    for (var redirects = 0; ; redirects++) {
      final addresses = await _resolve(target.host);
      operation.checkOpen();
      if (addresses.isEmpty || !addresses.every(_isGlobal)) {
        throw const FetchRefusal(FetchRefusalReason.address);
      }

      final client = HttpClient()
        ..autoUncompress = false
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (uri, _, _) => operation.connect(
          _connectTcp,
          addresses.first,
          uri,
          _tlsContext,
        );
      operation.client = client;
      try {
        final request = await client.getUrl(target);
        operation.checkOpen();
        request.followRedirects = false;
        final response = await request.close();
        operation.checkOpen();
        if (_isRedirect(response.statusCode)) {
          if (redirects == _maxRedirects) {
            throw const FetchRefusal(FetchRefusalReason.redirect);
          }
          target = _redirectTarget(target, response.headers);
          _validateUrl(target);
          continue;
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException('Unexpected HTTP status ${response.statusCode}');
        }

        final bytes = BytesBuilder(copy: false);
        await for (final chunk in _decodedBody(response)) {
          operation.checkOpen();
          if (chunk.length > byteCap - bytes.length) {
            throw const FetchRefusal(FetchRefusalReason.size);
          }
          bytes.add(chunk);
        }
        return (
          bytes: bytes.takeBytes(),
          url: target,
          cacheControl: List<String>.unmodifiable(
            response.headers[HttpHeaders.cacheControlHeader] ??
                const <String>[],
          ),
          age: List<String>.unmodifiable(
            response.headers[HttpHeaders.ageHeader] ?? const <String>[],
          ),
        );
      } finally {
        client.close(force: true);
        operation.client = null;
      }
    }
  }
}

Stream<List<int>> _decodedBody(HttpClientResponse response) {
  final encodings = response.headers[HttpHeaders.contentEncodingHeader];
  if (encodings == null) return response;
  if (encodings.length == 1) {
    switch (encodings.single.toLowerCase()) {
      case 'identity':
        return response;
      case 'gzip':
        return gzip.decoder.bind(response);
    }
  }
  throw const HttpException('Unsupported response content encoding');
}

void _validateUrl(Uri url) {
  if (url.scheme != 'https' ||
      url.host.isEmpty ||
      url.port == 0 ||
      url.port > 65535 ||
      url.authority.contains('@')) {
    throw const FetchRefusal(FetchRefusalReason.scheme);
  }
}

bool _isRedirect(int status) => switch (status) {
  HttpStatus.movedPermanently ||
  HttpStatus.found ||
  HttpStatus.seeOther ||
  HttpStatus.temporaryRedirect ||
  HttpStatus.permanentRedirect => true,
  _ => false,
};

Uri _redirectTarget(Uri from, HttpHeaders headers) {
  final locations = headers[HttpHeaders.locationHeader];
  if (locations == null || locations.length != 1 || locations.single.isEmpty) {
    throw const FetchRefusal(FetchRefusalReason.redirect);
  }
  final target = Uri.tryParse(locations.single);
  if (target == null) {
    throw const FetchRefusal(FetchRefusalReason.redirect);
  }
  return from.resolveUri(target);
}

bool _isGlobal(InternetAddress address) {
  final bytes = address.rawAddress;
  // Special-use prefixes from the IANA registries. Reject transition ranges
  // as well, since these can route to an embedded IPv4 address.
  if (address.type == InternetAddressType.IPv6) {
    if (bytes[0] & 0xe0 != 0x20) return false;
    return switch ((bytes[0], bytes[1], bytes[2], bytes[3])) {
      (0x20, 0x02, _, _) || // 6to4.
      (0x20, 0x01, <= 0x01, _) || // IETF protocol assignments.
      (0x20, 0x01, 0x0d, 0xb8) || // Documentation.
      (0x3f, 0xff, < 0x10, _) => false, // Documentation.
      _ => true,
    };
  }
  if (address.type != InternetAddressType.IPv4) return false;
  return switch ((bytes[0], bytes[1], bytes[2])) {
    (0 || 10 || 127 || >= 224, _, _) ||
    (100, >= 64 && <= 127, _) ||
    (169, 254, _) ||
    (172, >= 16 && <= 31, _) ||
    (192, 0, 0 || 2) ||
    (192, 88, 99) ||
    (192, 168, _) ||
    (198, 18 || 19, _) ||
    (198, 51, 100) ||
    (203, 0, 113) => false,
    _ => true,
  };
}

final class _FetchSlots {
  _FetchSlots(this.limit) {
    if (limit < 1) throw ArgumentError.value(limit, 'maxConcurrent');
  }

  final int limit;
  final _waiting = Queue<Completer<void>>();
  var _active = 0;

  Completer<void> acquire() {
    final slot = Completer<void>();
    if (_active == limit) {
      _waiting.addLast(slot);
    } else {
      _active++;
      slot.complete();
    }
    return slot;
  }

  void release(Completer<void> slot) {
    if (!slot.isCompleted) {
      _waiting.remove(slot);
      slot.complete();
    } else if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    } else {
      _active--;
    }
  }
}

final class _FetchOperation {
  HttpClient? client;
  var _closed = false;

  void checkOpen() {
    if (_closed) {
      throw const FetchRefusal(FetchRefusalReason.timeout);
    }
  }

  Future<ConnectionTask<Socket>> connect(
    GuardedTcpDial dial,
    InternetAddress address,
    Uri target,
    SecurityContext? context,
  ) async {
    checkOpen();
    final task = await dial(address, target.port);
    RawSocket? tcp;
    var cancelled = false;
    final socket = () async {
      final raw = await task.socket;
      tcp = raw;
      if (_closed || cancelled) {
        await raw.close();
        throw const FetchRefusal(FetchRefusalReason.timeout);
      }
      final secure = await RawSecureSocket.secure(
        raw,
        host: target.host,
        context: context,
      );
      if (_closed || cancelled) {
        await secure.close();
        throw const FetchRefusal(FetchRefusalReason.timeout);
      }
      return GuardedTlsSocket(secure, raw.close);
    }();
    void cancel() {
      cancelled = true;
      task.cancel();
      final raw = tcp;
      if (raw != null) unawaited(raw.close());
    }

    if (_closed) cancel();
    return ConnectionTask.fromSocket(socket, cancel);
  }

  void close() {
    _closed = true;
    client?.close(force: true);
  }
}
