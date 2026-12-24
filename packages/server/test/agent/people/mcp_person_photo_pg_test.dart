@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import 'package:tentura_server/api/http/request_context_io_adapter.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/service/guarded_fetcher.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';

const _decodedLimit = 2 * 1024 * 1024;
const _httpsPhoto = 'https://example.test/avatar.png';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_PERSON_PHOTO_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_person_photo',
  );
  final skip = await pgSkipReason(target);

  group('Updating a private person photo through MCP', () {
    final storage = _AvatarStorage();
    late _PhotoOrigin origin;
    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String owner;
    late String phantom;
    late String token;
    late JsonObject validBase64;

    setUpAll(() async {
      final png = _png(32, 24);
      validBase64 = {'base64': base64Encode(png)};
      origin = await _PhotoOrigin.start(png);
      expect(
        await origin.fetcher.fetch(Uri.parse(_httpsPhoto), byteCap: 1024),
        png,
        reason: 'the guarded HTTPS fixture serves the source PNG',
      );
      final oauth = await OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) async {
          final writer = await setUpAgentClientDatabase(
            target,
            maxConnectionCount: 1,
            oauthPreloadEnabled: false,
            contactMatchHmacKeys: '1:person-photo-test-key',
          );
          await getIt.unregister<RemoteStoragePort>();
          getIt.registerSingleton<RemoteStoragePort>(storage);
          // Inject the real guard with local DNS/dial/TLS fixtures, not a
          // fake that could return a photo without enforcing URL policy.
          if (getIt.isRegistered<GuardedFetcher>()) {
            await getIt.unregister<GuardedFetcher>();
          }
          getIt.registerSingleton<GuardedFetcher>(origin.fetcher);
          return writer;
        },
      );
      harness = McpPgFixture(oauth, requestContext: const {});
      people = PeopleReadPgFixture(harness);
    });

    setUp(() async {
      await harness.oauth.reset();
      storage.reset();
      origin.reset();
      owner = await people.createUser('Owner');
      token = await people.token(owner, scopes: ['people.write']);
      final imported = await getIt<PhantomCase>().importRows(
        ownerId: owner,
        keepContacts: true,
        contacts: [
          PhantomImportRow((
            name: 'Alice',
            emails: ['alice@example.test'],
            phones: [],
          )),
        ],
      );
      phantom = imported.created.single.id;
    });

    Future<http.Response> callUpdate(
      McpProbe probe,
      JsonObject photo, {
      required String operation,
      String? note,
    }) => probe.post(
      'tools/call',
      token: token,
      revision: '2025-11-25',
      params: {
        'name': 'tentura_person_update',
        'arguments': {
          'operation_id': operation,
          'person_id': phantom,
          'photo': photo,
          'note': ?note,
        },
      },
    );

    Future<JsonObject> update(
      JsonObject photo, {
      required String operation,
      bool refused = false,
    }) async {
      final response = await callUpdate(
        harness.probe,
        photo,
        operation: operation,
      );
      final result = requireResult(response);
      expect(
        result['isError'],
        refused ? isTrue : isNot(true),
        reason: 'Photo operation $operation: ${response.body}',
      );
      if (refused) {
        expect(
          result['structuredContent'],
          containsPair(
            'code',
            isA<String>().having((code) => code, 'code', isNotEmpty),
          ),
          reason: response.body,
        );
      }
      return result;
    }

    Future<List<JsonObject>> avatars() async => [
      for (final row in await harness.oauth.query(
        '''
SELECT object_key, width, height, blurhash, created_at
FROM public.person_private_avatar
WHERE owner_id = @owner AND subject_phantom_id = @phantom
''',
        {'owner': owner, 'phantom': phantom},
      ))
        row.toColumnMap(),
    ];

    Future<int> usage() async {
      final rows = await harness.oauth.query(
        '''
SELECT bytes FROM public.upload_daily_usage
WHERE user_id = @owner AND usage_date = (now() AT TIME ZONE 'UTC')::date
''',
        {'owner': owner},
      );
      return rows.isEmpty ? 0 : rows.single.single! as int;
    }

    Future<void> seedUsage(int bytes) async {
      await harness.oauth.query(
        '''
INSERT INTO public.upload_daily_usage (user_id, usage_date, bytes)
VALUES (@owner, (now() AT TIME ZONE 'UTC')::date, @bytes)
ON CONFLICT (user_id, usage_date) DO UPDATE SET bytes = EXCLUDED.bytes
''',
        {'owner': owner, 'bytes': bytes},
      );
    }

    Future<JsonObject> avatar() async {
      final rows = await avatars();
      expect(
        rows,
        hasLength(1),
        reason: 'one avatar for this owner and person',
      );
      expect(rows.single['object_key'], startsWith('private/$owner/'));
      return rows.single;
    }

    Future<Uint8List> storedBytes(JsonObject row) async {
      final key = row['object_key']! as String;
      expect(storage.puts.map((put) => put.key), contains(key));
      return storage.getObject(key);
    }

    Future<void> expectRefusal(JsonObject photo) async {
      final before = await usage();
      await update(photo, operation: 'refused-photo', refused: true);
      expect(await avatars(), isEmpty);
      expect(storage.puts, isEmpty);
      expect(await usage(), before);
    }

    // A positive control prevents blanket rejection of the photo field from
    // satisfying a refusal test. Use a fresh operation ID for the new input.
    Future<void> expectAccepted(JsonObject photo) async {
      await update(photo, operation: 'accepted-photo');
      expect(await storedBytes(await avatar()), isNotEmpty);
    }

    for (final (label, address) in const [
      ('loopback', '127.0.0.1'),
      ('a private IPv4 address', '10.0.0.1'),
    ]) {
      test(
        'a photo host resolving to $label is refused before dialing',
        () async {
          const photo = {'url': _httpsPhoto};
          origin.answer = InternetAddress(address);
          await expectRefusal(photo);
          expect(origin.dials, isEmpty);
          expect(origin.requests, isEmpty);
          expect(origin.lookups, contains('example.test'));

          origin.reset();
          await expectAccepted(photo);
        },
      );
    }

    test('a PNG fetched over HTTPS is stored as a decodable JPEG', () async {
      await update({'url': _httpsPhoto}, operation: 'https-photo');
      expect(origin.requests, ['/avatar.png']);
      final bytes = await storedBytes(await avatar());
      expect(bytes.take(2), [0xff, 0xd8]);
      expect(image.decodeJpg(bytes), isNotNull);
    });

    test('a large base64 PNG is resized to a 1024-wide private JPEG', () async {
      final png = _png(3000, 2000);
      expect(png.length, lessThan(_decodedLimit), reason: 'input fixture');
      await update({'base64': base64Encode(png)}, operation: 'large-png');
      final row = await avatar();
      expect(row['width'], 1024);
      expect(row['height'], anyOf(682, 683));
      expect((await storedBytes(row)).take(2), [0xff, 0xd8]);
    });

    test('a 2048x2048 base64 JPEG is stored as a 1024x1024 JPEG', () async {
      final jpeg = image.encodeJpg(image.Image(width: 2048, height: 2048));
      expect(jpeg.length, lessThan(_decodedLimit), reason: 'input fixture');
      await update({'base64': base64Encode(jpeg)}, operation: 'large-jpeg');

      final row = await avatar();
      expect(row['width'], 1024);
      expect(row['height'], 1024);
      final bytes = await storedBytes(row);
      expect(bytes.take(2), [0xff, 0xd8]);
      final decoded = image.decodeJpg(bytes);
      expect(decoded?.width, 1024);
      expect(decoded?.height, 1024);
    });

    test(
      'the decoded 2 MiB cutoff accepts the limit but refuses one byte over',
      () async {
        final jpeg = _jpegPaddedTo(_decodedLimit + 1);
        expect(jpeg.length, _decodedLimit + 1);
        expect(image.decodeJpg(jpeg), isNotNull, reason: 'valid image fixture');
        await expectRefusal({'base64': base64Encode(jpeg)});
        await expectAccepted({
          'base64': base64Encode(_jpegPaddedTo(_decodedLimit)),
        });
      },
    );

    test('base64 that is not an image is refused without charge', () async {
      await expectRefusal({'base64': base64Encode(utf8.encode('hello'))});
      await expectAccepted(validBase64);
    });

    test('a plain HTTP photo URL is refused', () async {
      await expectRefusal({'url': 'http://example.test/avatar.png'});
      expect(origin.dials, isEmpty);
      await expectAccepted({'url': _httpsPhoto});
    });

    test('supplying both photo sources is refused', () async {
      await expectRefusal({...validBase64, 'url': _httpsPhoto});
      await expectAccepted(validBase64);
    });

    test(
      'today’s upload usage increases by the stored JPEG byte length',
      () async {
        await seedUsage(17);
        final before = await usage();
        await update(validBase64, operation: 'metered-photo');
        final bytes = await storedBytes(await avatar());
        expect(bytes, isNotEmpty);
        expect(await usage(), before + bytes.length);
      },
    );

    test(
      'a full daily budget refuses a photo without increasing usage',
      () async {
        final cap = getIt<Env>().uploadDailyCapBytes;
        await seedUsage(cap);
        expect(await usage(), cap);
        await expectRefusal(validBase64);

        await seedUsage(0);
        await expectAccepted(validBase64);
      },
    );

    test(
      'replaying the same operation stores and charges for one photo',
      () async {
        final before = await usage();
        final firstResult = await update(
          validBase64,
          operation: 'replayed-photo',
        );
        expect(
          firstResult['structuredContent'],
          containsPair('person_id', phantom),
        );
        final firstAvatar = await avatar();
        final bytes = Uint8List.fromList(await storedBytes(firstAvatar));
        expect(bytes, isNotEmpty);
        expect(await usage(), before + bytes.length);

        final replayResult = await update(
          validBase64,
          operation: 'replayed-photo',
        );
        expect(
          replayResult,
          firstResult,
          reason: 'replay returns the original tool result',
        );
        final replayAvatar = await avatar();
        expect(
          replayAvatar,
          firstAvatar,
          reason: 'replay preserves the saved avatar metadata',
        );
        expect(await storedBytes(replayAvatar), orderedEquals(bytes));
        expect(storage.puts.map((put) => put.key), [firstAvatar['object_key']]);
        expect(await usage(), before + bytes.length);
      },
    );

    group('Recovering from a photo update failure', () {
      late McpProbe wire;

      setUpAll(() async {
        // Unlike the in-process probe, the HTTP server turns an uncaught
        // exception into the response an MCP client would actually receive.
        final server = await shelf_io.serve(
          requestContextIoAdapter(harness.oauth.api),
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => server.close(force: true));
        final client = http.Client();
        addTearDown(client.close);
        wire = McpProbe(client, Uri.parse('http://127.0.0.1:${server.port}'));
      });

      void expectToolRefusal(http.Response response, String code) {
        final result = requireResult(response);
        expect(result['isError'], isTrue, reason: response.body);
        expect(result['structuredContent'], containsPair('code', code));
      }

      Future<void> expectNoPublishedPhoto({int charged = 0}) async {
        expect(await avatars(), isEmpty);
        expect(await usage(), charged);
      }

      Future<void> expectRetrySucceeds(
        JsonObject photo,
        String operation,
      ) async {
        final response = await callUpdate(wire, photo, operation: operation);
        final result = requireResult(response);
        final content = result['structuredContent'];
        expect(content, isNot(containsPair('code', 'operation_in_progress')));
        expect(result['isError'], isNot(true), reason: response.body);
        expect(content, containsPair('person_id', phantom));
        final row = await avatar();
        final jpeg = await storedBytes(row);
        expect(image.decodeJpg(jpeg), isNotNull);
        expect(storage.puts.map((put) => put.key), [row['object_key']]);
        expect(await usage(), jpeg.length);
      }

      test(
        'a DNS refusal lets the same request succeed after DNS recovers',
        () async {
          const operation = 'retry-photo';
          const photo = {'url': _httpsPhoto};
          origin.answer = InternetAddress.loopbackIPv4;
          final response = await callUpdate(wire, photo, operation: operation);
          expectToolRefusal(
            response,
            '${const IdWrongException().code.codeNumber}',
          );
          expect(origin.lookups, contains('example.test'));
          expect(origin.dials, isEmpty);
          expect(storage.puts, isEmpty);
          await expectNoPublishedPhoto();

          origin.reset();
          await expectRetrySucceeds(photo, operation);
        },
      );

      test(
        'a quota refusal lets the same request succeed when quota is available',
        () async {
          const operation = 'retry-capped';
          final cap = getIt<Env>().uploadDailyCapBytes;
          await seedUsage(cap);
          final response = await callUpdate(
            wire,
            validBase64,
            operation: operation,
          );
          expectToolRefusal(
            response,
            '${const RateLimitedException().code.codeNumber}',
          );
          expect(storage.puts, isEmpty);
          await expectNoPublishedPhoto(charged: cap);

          await seedUsage(0);
          await expectRetrySucceeds(validBase64, operation);
        },
      );

      test(
        'a failed storage PUT lets the same request succeed after storage recovers',
        () async {
          const operation = 'retry-storage';
          storage.failNextPut = true;
          final response = await callUpdate(
            wire,
            validBase64,
            operation: operation,
          );
          // A non-domain storage exception need not use the tool refusal format.
          if (response.statusCode < 500) {
            expect(response.statusCode, 200, reason: response.body);
            final envelope = jsonDecode(response.body) as JsonObject;
            expect(envelope['jsonrpc'], '2.0');
            expect(envelope['id'], probeId);
            expect(
              envelope,
              anyOf(
                containsPair('error', isA<JsonObject>()),
                containsPair('result', containsPair('isError', true)),
              ),
            );
          }
          expect(storage.failNextPut, isFalse, reason: 'the PUT was attempted');
          expect(storage.puts, isEmpty);
          await expectNoPublishedPhoto();

          await expectRetrySucceeds(validBase64, operation);
        },
      );

      test(
        'a refused note rolls back photo publication and can be retried',
        () async {
          const operation = 'retry-photo-and-note';
          final note = 'x' * 4001;
          for (var attempt = 1; attempt <= 2; attempt++) {
            final response = await callUpdate(
              wire,
              validBase64,
              operation: operation,
              note: note,
            );
            // On retry the unchanged invalid note should be refused again, not
            // masked by operation_in_progress.
            expectToolRefusal(
              response,
              '${const PayloadTooLargeException().code.codeNumber}',
            );
            expect(storage.puts, hasLength(attempt));
            await expectNoPublishedPhoto();
          }
        },
      );

      for (final (label, failPut) in const [
        ('completion', false),
        ('failure cleanup', true),
      ]) {
        test(
          'an expired claim during $label returns a stale-fence tool refusal',
          () async {
            const operation = 'expired-photo-claim';
            storage.failNextPut = failPut;
            storage.onPut = () async {
              final changed = await harness.oauth.query(
                '''
UPDATE public.agent_operation
SET lease_until = clock_timestamp() - interval '1 second'
WHERE tool = 'tentura_person_update' AND operation_id = @op
''',
                {'op': operation},
              );
              expect(
                changed.affectedRows,
                1,
                reason: 'expire the active claim',
              );
            };

            final response = await callUpdate(
              wire,
              validBase64,
              operation: operation,
            );
            expect(storage.failNextPut, isFalse);
            expect(storage.puts, hasLength(failPut ? 0 : 1));
            await expectNoPublishedPhoto();
            expectToolRefusal(response, 'stale_fence');
          },
        );
      }
    });
  }, skip: skip);
}

Uint8List _png(int width, int height) => image.encodePng(
  image.Image(width: width, height: height, numChannels: 1),
);

// Add legal JPEG comments rather than malformed image data, so a decoder
// refusing garbage cannot mask a missing decoded-byte limit.
Uint8List _jpegPaddedTo(int length) {
  final jpeg = image.encodeJpg(image.Image(width: 8, height: 8));
  final padded = Uint8List(length)..setRange(0, 2, jpeg);
  var offset = 2;
  var remaining = length - jpeg.length;
  while (remaining > 0) {
    var size = remaining.clamp(4, 65537);
    final tail = remaining - size;
    if (tail > 0 && tail < 4) size -= 4 - tail;
    final segmentLength = size - 2;
    padded[offset] = 0xff;
    padded[offset + 1] = 0xfe;
    padded[offset + 2] = segmentLength >> 8;
    padded[offset + 3] = segmentLength & 0xff;
    offset += size;
    remaining -= size;
  }
  return padded..setRange(offset, length, jpeg, 2);
}

final class _AvatarStorage implements RemoteStoragePort {
  final puts = <({String key, Uint8List bytes})>[];
  bool failNextPut = false;
  Future<void> Function()? onPut;

  void reset() {
    puts.clear();
    failNextPut = false;
    onPut = null;
  }

  @override
  Future<String> putObject(
    String path,
    Stream<Uint8List> bytes, {
    Map<String, String>? metadata,
  }) async {
    final buffer = BytesBuilder(copy: false);
    await bytes.forEach(buffer.add);
    await onPut?.call();
    if (failNextPut) {
      failNextPut = false;
      throw StateError('Storage PUT failed');
    }
    puts.add((key: path, bytes: buffer.takeBytes()));
    return path;
  }

  @override
  Future<Uint8List> getObject(String path) async =>
      puts.lastWhere((put) => put.key == path).bytes;

  @override
  Future<void> removeObject(String path) async {}
}

final class _PhotoOrigin {
  _PhotoOrigin(HttpServer server, SecurityContext trust, Uint8List png) {
    fetcher = GuardedFetcher(
      resolve: (host) async {
        lookups.add(host);
        return [answer];
      },
      connectTcp: (ip, _) {
        dials.add(ip.address);
        return RawSocket.startConnect(
          InternetAddress.loopbackIPv4,
          server.port,
        );
      },
      tlsContext: trust,
    );
    server.listen((request) async {
      requests.add(request.uri.path);
      request.response
        ..headers.contentType = ContentType('image', 'png')
        ..contentLength = png.length
        ..add(png);
      await request.response.close();
    });
  }

  static final _globalAddress = InternetAddress('93.184.216.34');
  InternetAddress answer = _globalAddress;
  final lookups = <String>[];
  final dials = <String>[];
  final requests = <String>[];
  late final GuardedFetcher fetcher;

  static Future<_PhotoOrigin> start(Uint8List png) async {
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
    addTearDown(() => server.close(force: true));
    return _PhotoOrigin(server, trust, png);
  }

  void reset() {
    answer = _globalAddress;
    lookups.clear();
    dials.clear();
    requests.clear();
  }
}
