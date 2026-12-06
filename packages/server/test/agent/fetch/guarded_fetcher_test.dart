import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/service/guarded_fetcher.dart';

const _publicIp = '93.184.216.34';
const _smallCap = 64 * 1024;
const _largeCap = 5 * 1024 * 1024;
const _outerDeadline = Duration(seconds: 6);
const _testBudget = Duration(milliseconds: 900);
const _testBudgetGuard = Duration(milliseconds: 1150);
const _slowHop = Duration(milliseconds: 600);
const _success = [10, 0, 255, 13];
final _document = Uri.https('example.test', '/doc');

void main() {
  late _TlsUpstream upstream;
  late _Resolver resolver;

  setUpAll(() async {
    final fixture = await _TlsUpstream.start();
    try {
      final socket = await fixture.connect(
        InternetAddress(_publicIp),
        'example.test',
      );
      socket.write(
        'GET /doc HTTP/1.1\r\nHost: example.test\r\nConnection: close\r\n\r\n',
      );
      final reply = await socket
          .expand((chunk) => chunk)
          .toList()
          .timeout(_outerDeadline);
      expect(reply.sublist(reply.length - _success.length), _success);
      expect(fixture.serverNames, ['example.test']);
    } finally {
      await fixture.close();
    }
  });

  setUp(() async {
    upstream = await _TlsUpstream.start();
    addTearDown(upstream.close);
    resolver = _Resolver();
  });

  Future<FetchOutcome> Function(Uri, {int byteCap}) fetcher({
    int maxConcurrent = 2,
    Duration? totalTimeout,
  }) {
    final service = GuardedFetcher(
      resolve: resolver.resolve,
      connectTcp: upstream.connectTcp,
      tlsContext: upstream.trust,
      maxConcurrent: maxConcurrent,
      totalTimeout: totalTimeout ?? const Duration(seconds: 5),
    );
    return (url, {byteCap = _smallCap}) async {
      try {
        return (
          bytes: await service.fetch(url, byteCap: byteCap),
          refusal: null,
        );
      } on FetchRefusal catch (refusal) {
        return (bytes: null, refusal: refusal.reason);
      }
    };
  }

  group('refuses non-global addresses before opening a connection', () {
    for (final (label, address) in const [
      ('private 10/8', '10.0.0.1'),
      ('private 172.16/12', '172.16.0.1'),
      ('private 192.168/16', '192.168.1.1'),
      ('IPv4 loopback', '127.0.0.1'),
      ('IPv6 loopback', '::1'),
      ('IPv4 link-local metadata', '169.254.169.254'),
      ('IPv6 link-local', 'fe80::1'),
      ('carrier-grade NAT', '100.64.0.1'),
      ('carrier-grade NAT metadata', '100.100.100.200'),
      ('IPv4 multicast', '224.0.0.1'),
      ('IPv6 multicast', 'ff02::1'),
      ('IPv6 unique local', 'fc00::1'),
      ('IPv6 unique-local metadata', 'fd00:ec2::254'),
      ('IPv4-mapped IPv6 loopback', '::ffff:127.0.0.1'),
      ('IPv4-compatible IPv6 loopback', '::127.0.0.1'),
      ('IPv4 unspecified', '0.0.0.0'),
      ('IPv4 this-network address', '0.1.2.3'),
    ]) {
      test(label, () async {
        resolver.answer = (_) => [address];
        final outcome = await fetcher()(_document);
        _expectRefusal(outcome, FetchRefusalReason.address);
        expect(upstream.connections, isEmpty);
        expect(resolver.lookups, ['example.test']);
      });
    }

    test('a DNS answer mixing global and private addresses', () async {
      resolver.answer = (_) => [_publicIp, '10.0.0.5'];
      final outcome = await fetcher()(_document);
      expect(upstream.connections, isEmpty);
      _expectRefusal(outcome, FetchRefusalReason.address);
    });
  });

  test('returns HTTPS bytes from the resolved IP with the URL host', () async {
    final outcome = await fetcher()(_document);
    _expectBytes(outcome, _success);
    expect(upstream.connections, [_publicIp]);
    expect(upstream.requests.single.host, 'example.test');
    expect(upstream.serverNames, ['example.test']);
  });

  test('a resolver that rebinds is queried only once per hop', () async {
    resolver.answer = (_) => [
      if (resolver.lookups.length == 1) _publicIp else '127.0.0.1',
    ];
    final outcome = await fetcher()(_document);
    _expectBytes(outcome, _success);
    expect(resolver.lookups, ['example.test']);
    expect(upstream.connections, [_publicIp]);
  });

  group('refuses URLs without HTTPS before DNS or TCP', () {
    for (final (label, url) in const [
      ('HTTP', 'http://example.test/'),
      ('FTP', 'ftp://example.test/'),
      ('no scheme', '//example.test/'),
    ]) {
      test(label, () async {
        final outcome = await fetcher()(Uri.parse(url));
        expect(resolver.lookups, isEmpty);
        expect(upstream.connections, isEmpty);
        _expectRefusal(outcome, FetchRefusalReason.scheme);
      });
    }
  });

  test('refuses credentials embedded in a URL', () async {
    final outcome = await fetcher()(
      Uri.parse('https://user:pass@example.test/doc'),
    );
    _expectRefusal(outcome, FetchRefusalReason.scheme);
    expect(upstream.connections, isEmpty);
    expect(upstream.requests, isEmpty);
  });

  test('redirect hops send neither cookies nor authorization', () async {
    upstream.respond = (request) async {
      if (request.uri.path == '/doc') {
        request.response.cookies.add(Cookie('session', 'fixture'));
        _redirect(request, '/next');
      } else {
        request.response.add(_success);
      }
    };
    final outcome = await fetcher()(_document);
    _expectBytes(outcome, _success);
    expect(upstream.paths, ['/doc', '/next']);
    for (final request in upstream.requests) {
      expect(request.cookie, isNull);
      expect(request.authorization, isNull);
    }
  });

  group('redirect limits', () {
    test(
      'returns the destination body after exactly three redirects',
      () async {
        upstream.respond = _chain(3);
        final outcome = await fetcher()(Uri.https('example.test', '/0'));
        _expectBytes(outcome, _success);
        expect(upstream.paths, ['/0', '/1', '/2', '/3']);
        expect(resolver.lookups, List.filled(4, 'example.test'));
      },
    );

    test(
      'refuses a fourth redirect without requesting its destination',
      () async {
        upstream.respond = _chain(4);
        final outcome = await fetcher()(Uri.https('example.test', '/0'));
        _expectRefusal(outcome, FetchRefusalReason.redirect);
        expect(upstream.paths, ['/0', '/1', '/2', '/3']);
      },
    );
  });

  test('refuses redirect from HTTPS to HTTP', () async {
    upstream.respond = (request) async =>
        _redirect(request, 'http://example.test/next');
    final outcome = await fetcher()(_document);
    _expectRefusal(outcome, FetchRefusalReason.scheme);
    expect(resolver.lookups, ['example.test']);
    expect(upstream.paths, ['/doc']);
  });

  group('validates the address of a redirect target before connecting', () {
    for (final (label, address) in const [
      ('private IPv4', '192.168.1.1'),
      ('link-local metadata', '169.254.169.254'),
    ]) {
      test(label, () async {
        upstream.respond = (request) async =>
            _redirect(request, 'https://other.example.test/next');
        resolver.answer = (host) => [
          if (host == 'example.test') _publicIp else address,
        ];
        final outcome = await fetcher()(_document);
        _expectRefusal(outcome, FetchRefusalReason.address);
        expect(resolver.lookups, ['example.test', 'other.example.test']);
        expect(upstream.connections, [_publicIp]);
        expect(upstream.paths, ['/doc']);
      });
    }
  });

  test('byte cap applies to each call and also to plain bodies', () async {
    final body = _body(70000);
    upstream.respond = (request) async => request.response.add(body);
    final fetch = fetcher();
    final allowed = await fetch(_document, byteCap: _largeCap);
    final denied = await fetch(_document, byteCap: _smallCap);
    _expectBytes(allowed, body);
    _expectRefusal(denied, FetchRefusalReason.size);
    expect(upstream.paths, ['/doc', '/doc']);
  });

  test('gzip is refused when only its expanded size exceeds the cap', () async {
    final compressed = gzip.encode(_body(200 * 1024));
    expect(compressed.length, lessThan(_smallCap));
    upstream.respond = (request) async => _sendGzip(request, compressed);
    _expectRefusal(await fetcher()(_document), FetchRefusalReason.size);
    expect(upstream.paths, ['/doc']);
  });

  test('returns the expanded bytes of gzip under the cap', () async {
    final body = _body(4096);
    final compressed = gzip.encode(body);
    upstream.respond = (request) async => _sendGzip(request, compressed);
    _expectBytes(await fetcher()(_document), body);
    expect(upstream.paths, ['/doc']);
  });

  test('the default deadline includes DNS and expires after five seconds', () {
    fakeAsync((clock) {
      final pendingDns = Completer<List<InternetAddress>>();
      final service = GuardedFetcher(
        resolve: (_) => pendingDns.future,
        connectTcp: upstream.connectTcp,
      );
      FetchRefusalReason? reason;
      final fetch = service.fetch(_document, byteCap: _smallCap);
      unawaited(
        fetch.then<void>(
          (_) => fail('A fetch with no DNS response returned bytes'),
          onError: (Object error, StackTrace stack) {
            if (error is! FetchRefusal) Error.throwWithStackTrace(error, stack);
            reason = error.reason;
          },
        ),
      );

      clock.elapse(const Duration(milliseconds: 4999));
      expect(reason, isNull);
      clock.elapse(const Duration(milliseconds: 1));
      expect(reason, FetchRefusalReason.timeout);
      pendingDns.complete([InternetAddress(_publicIp)]);
      clock.flushMicrotasks();
      expect(upstream.connections, isEmpty);
    });
  });

  test('the whole-fetch deadline interrupts a stalled response body', () async {
    final release = _heldResponse();
    final flushedBodies = <String>[];
    upstream.respond = (request) async {
      request.response
        ..contentLength = 2
        ..add([1]);
      await request.response.flush();
      flushedBodies.add(request.uri.path);
      await release.future;
    };
    final outcome = await fetcher(totalTimeout: _testBudget)(
      _document,
    ).timeout(_testBudgetGuard);
    _expectRefusal(outcome, FetchRefusalReason.timeout);
    expect(upstream.paths, ['/doc']);
    expect(flushedBodies, ['/doc']);
  });

  test(
    'the deadline closes a TCP connection stalled in TLS negotiation',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final hello = Completer<void>();
      final disconnected = Completer<void>();
      server.listen((socket) {
        addTearDown(socket.destroy);
        socket.listen(
          (_) {
            if (!hello.isCompleted) hello.complete();
          },
          onDone: disconnected.complete,
        );
      });
      final service = GuardedFetcher(
        resolve: resolver.resolve,
        connectTcp: (_, _) =>
            RawSocket.startConnect(server.address, server.port),
        totalTimeout: _testBudget,
        maxConcurrent: 1,
      );

      final refusal = expectLater(
        service.fetch(_document, byteCap: _smallCap).timeout(_testBudgetGuard),
        throwsA(
          isA<FetchRefusal>().having(
            (failure) => failure.reason,
            'reason',
            FetchRefusalReason.timeout,
          ),
        ),
      );
      await Future.wait([hello.future, disconnected.future, refusal]).timeout(
        _testBudgetGuard,
      );
    },
  );

  test('two slow redirects draw from one deadline', () async {
    upstream.respond = (request) async {
      await Future<void>.delayed(_slowHop);
      _redirect(request, request.uri.path == '/doc' ? '/next' : '/last');
    };
    final outcome = await fetcher(totalTimeout: _testBudget)(
      _document,
    ).timeout(_testBudgetGuard);
    _expectRefusal(outcome, FetchRefusalReason.timeout);
    expect(upstream.paths, ['/doc', '/next']);
  });

  test(
    'the third fetch waits until one of two active slots is released',
    () async {
      final firstRelease = _heldResponse();
      final secondRelease = _heldResponse();
      final firstPairArrived = Completer<void>();
      upstream.respond = (request) async {
        if (upstream.requests.length == 2) firstPairArrived.complete();
        switch (request.uri.path) {
          case '/first':
            await firstRelease.future;
          case '/second':
            await secondRelease.future;
        }
        request.response.add(_success);
      };
      final fetch = fetcher();
      final first = fetch(
        _document.replace(path: '/first'),
      ).timeout(_outerDeadline);
      final second = fetch(
        _document.replace(path: '/second'),
      ).timeout(_outerDeadline);
      final third = fetch(
        _document.replace(path: '/third'),
      ).timeout(_outerDeadline);
      first.ignore();
      second.ignore();
      third.ignore();
      await Future.any([
        firstPairArrived.future,
        third,
      ]).timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(upstream.paths, unorderedEquals(['/first', '/second']));
      expect(upstream.connections, hasLength(2));
      firstRelease.complete();
      _expectBytes(await first, _success);
      _expectBytes(await third, _success);
      expect(upstream.paths.last, '/third');
      expect(upstream.peakActive, 2);
      secondRelease.complete();
      _expectBytes(await second, _success);
    },
  );

  test(
    'time waiting for a slot reduces the budget left for its body',
    () async {
      final release = _heldResponse();
      final firstArrived = Completer<void>();
      final waitingArrived = Completer<void>();
      upstream.respond = (request) async {
        if (request.uri.path == '/doc') {
          firstArrived.complete();
          await release.future;
          request.response.add(_success);
        } else {
          waitingArrived.complete();
          await Future<void>.delayed(_slowHop);
          request.response.add(_success);
        }
      };
      final fetch = fetcher(maxConcurrent: 1, totalTimeout: _testBudget);
      final first = fetch(_document).timeout(_testBudgetGuard)..ignore();
      await Future.any([firstArrived.future, first]).timeout(
        _testBudgetGuard,
      );
      expect(upstream.paths, ['/doc']);
      final waiting = fetch(_document.replace(path: '/waiting')).timeout(
        _testBudgetGuard,
      )..ignore();
      await Future<void>.delayed(_slowHop);
      expect(waitingArrived.isCompleted, isFalse);
      release.complete();
      _expectBytes(await first, _success);
      _expectRefusal(await waiting, FetchRefusalReason.timeout);
      expect(upstream.paths, ['/doc', '/waiting']);
    },
  );
}

typedef FetchOutcome = ({List<int>? bytes, FetchRefusalReason? refusal});

void _expectBytes(FetchOutcome outcome, List<int> bytes) {
  expect(outcome.bytes, orderedEquals(bytes));
  expect(outcome.refusal, isNull);
}

void _expectRefusal(FetchOutcome outcome, FetchRefusalReason reason) {
  expect(outcome.refusal, reason);
  expect(outcome.bytes, isNull);
}

Uint8List _body(int length) =>
    Uint8List.fromList(List.generate(length, (index) => index % 251));

void _sendGzip(HttpRequest request, List<int> compressed) {
  request.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
  request.response.add(compressed);
}

void _redirect(HttpRequest request, String location) {
  request.response
    ..statusCode = HttpStatus.found
    ..headers.set(HttpHeaders.locationHeader, location);
}

Future<void> Function(HttpRequest) _chain(int redirects) => (request) async {
  final index = int.parse(request.uri.pathSegments.single);
  if (index < redirects) {
    _redirect(request, '/${index + 1}');
  } else {
    request.response.add(_success);
  }
};

Completer<void> _heldResponse() {
  final release = Completer<void>();
  addTearDown(() {
    if (!release.isCompleted) release.complete();
  });
  return release;
}

class _Resolver {
  final lookups = <String>[];
  List<String> Function(String) answer = (_) => [_publicIp];

  Future<List<InternetAddress>> resolve(String host) async {
    lookups.add(host);
    return answer(host).map(InternetAddress.new).toList();
  }
}

class _TlsUpstream {
  _TlsUpstream(this.server, this.proxy, this.trust);

  final HttpServer server;
  final ServerSocket proxy;
  final SecurityContext trust;
  final connections = <String>[];
  final serverNames = <String>[];
  final requests =
      <({String path, String? host, String? cookie, String? authorization})>[];
  final _sockets = <Socket>[];
  int _active = 0;
  int peakActive = 0;

  List<String> get paths => [for (final request in requests) request.path];

  Future<void> Function(HttpRequest) respond = (request) async =>
      request.response
        ..contentLength = _success.length
        ..add(_success);

  static Future<_TlsUpstream> start() async {
    const fixtures = 'test/agent/fetch/fixtures';
    const certificate = '$fixtures/tentura-guarded-fetch-test-cert.pem';
    final tls = SecurityContext()
      ..useCertificateChain(certificate)
      ..usePrivateKey('$fixtures/tentura-guarded-fetch-test-key.pem');
    final trust = SecurityContext()..setTrustedCertificates(certificate);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      tls,
    );
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final upstream = _TlsUpstream(server, proxy, trust);
    server.listen(upstream._reply);
    proxy.listen(upstream._tunnel);
    return upstream;
  }

  Future<ConnectionTask<RawSocket>> connectTcp(InternetAddress ip, int _) {
    connections.add(ip.address);
    return RawSocket.startConnect(InternetAddress.loopbackIPv4, proxy.port);
  }

  Future<SecureSocket> connect(InternetAddress ip, String tlsName) async {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      proxy.port,
    );
    _sockets.add(socket);
    final secured = await SecureSocket.secure(
      socket,
      host: tlsName,
      context: trust,
    );
    _sockets.add(secured);
    return secured;
  }

  Future<void> _tunnel(Socket client) async {
    _sockets.add(client);
    final target = await Socket.connect(
      InternetAddress.loopbackIPv4,
      server.port,
    );
    _sockets.add(target);
    client.done.ignore();
    target.done.ignore();
    final hello = BytesBuilder();
    var recordedHello = false;
    client.listen(
      (bytes) {
        if (!recordedHello) {
          hello.add(bytes);
          final buffered = hello.toBytes();
          if (buffered.length >= 5) {
            final recordLength = ByteData.sublistView(buffered).getUint16(3);
            if (buffered.length >= 5 + recordLength) {
              recordedHello = true;
              final name = _clientHelloServerName(buffered);
              if (name != null) serverNames.add(name);
            }
          }
        }
        target.add(bytes);
      },
      onDone: target.close,
      onError: (Object _) => target.destroy(),
    );
    target.listen(
      client.add,
      onDone: client.close,
      onError: (Object _) => client.destroy(),
    );
  }

  Future<void> _reply(HttpRequest request) async {
    requests.add((
      path: request.uri.path,
      host: request.headers.value(HttpHeaders.hostHeader),
      cookie: request.headers.value(HttpHeaders.cookieHeader),
      authorization: request.headers.value(HttpHeaders.authorizationHeader),
    ));
    _active++;
    if (_active > peakActive) peakActive = _active;
    request.response.done.ignore();
    try {
      await respond(request);
      await request.response.close();
    } on IOException {
      // The service may close a connection when it refuses the response.
    } finally {
      _active--;
    }
  }

  Future<void> close() async {
    await proxy.close();
    for (final socket in _sockets) {
      socket.destroy();
    }
    await server.close(force: true);
  }
}

/// Reads the server_name extension from the local client's first TLS record.
String? _clientHelloServerName(Uint8List record) {
  if (record[0] != 22 || record[5] != 1) return null;
  final fields = ByteData.sublistView(record);
  // Skip the record and handshake headers, client version and random.
  var offset = 43;
  offset += 1 + record[offset]; // Session ID.
  offset += 2 + fields.getUint16(offset); // Cipher suites.
  offset += 1 + record[offset]; // Compression methods.
  final extensionEnd = offset + 2 + fields.getUint16(offset);
  offset += 2;
  while (offset < extensionEnd) {
    final type = fields.getUint16(offset);
    final length = fields.getUint16(offset + 2);
    offset += 4;
    if (type == 0 && record[offset + 2] == 0) {
      final nameLength = fields.getUint16(offset + 3);
      return ascii.decode(record.sublist(offset + 5, offset + 5 + nameLength));
    }
    offset += length;
  }
  return null;
}
