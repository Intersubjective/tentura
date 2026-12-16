@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/repository/agent_auth_repository.dart';
import 'package:tentura_server/data/service/guarded_cimd_document_fetcher.dart';
import 'package:tentura_server/data/service/guarded_fetcher.dart';
import 'package:tentura_server/domain/port/cimd_document_fetcher.dart';
import 'package:tentura_server/domain/use_case/cimd_client_resolver.dart';

import '../../support/disposable_pg_target.dart';
import 'chatgpt_cimd_fixture.dart';

const _clientId = 'https://app.example/client.json';
const _claude = 'https://claude.ai/oauth/mcp-oauth-client-metadata';
const _claudeCode = 'https://claude.ai/oauth/claude-code-client-metadata';
const _redirect = 'https://app.example/cb';

Map<String, Object?> _metadata(String id) => {
  'client_id': id,
  'client_name': 'An OAuth client',
  'redirect_uris': [_redirect],
  'token_endpoint_auth_method': 'none',
};

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CIMD_CLIENT_TEST_DB',
    defaultNamePrefix: 'tentura_test_cimd_client',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Connection writer;
  late AgentAuthRepository repository;
  late CimdClientResolver resolver;
  late _RecordingFetcher fetcher;
  late DateTime now;

  setUpAll(() async {
    final session = await setUpDisposablePgWriter(target: target);
    final db = openDisposablePgDatabase(target);
    addTearDown(() => tearDownDisposablePgWriter(session: session, drift: db));
    writer = session.writer;
    repository = AgentAuthRepository(db);
  });

  setUp(() async {
    await writer.execute('DELETE FROM public.agent_client');
    now = DateTime.utc(2040);
    fetcher = _RecordingFetcher();
    resolver = CimdClientResolver(repository, fetcher, clock: () => now);
  });

  test(
    'refuses a document claiming a different client ID without storing it',
    () async {
      fetcher.metadata = _metadata('https://other.example/client.json');

      expect(await resolver.resolve(_clientId), isNull);
      expect(fetcher.calls, [Uri.parse(_clientId)]);
      expect(await repository.readClient(_clientId), isNull);
      expect(
        await repository.readClient('https://other.example/client.json'),
        isNull,
      );
    },
  );

  test('rejects an HTTP client ID before calling the fetcher', () async {
    const httpId = 'http://app.example/client.json';

    expect(await resolver.resolve(httpId), isNull);
    expect(fetcher.calls, isEmpty);
    expect(await repository.readClient(httpId), isNull);
  });

  for (final (label, field, value) in [
    ('a redirect fragment', 'redirect_uris', ['https://app.example/cb#x']),
    ('an empty redirect list', 'redirect_uris', <String>[]),
    ('an empty client name', 'client_name', ''),
    ('a 101-character client name', 'client_name', 'x' * 101),
    ('a JavaScript logo URI', 'logo_uri', 'javascript:alert(1)'),
    ('an HTTP logo URI', 'logo_uri', 'http://app.example/logo.png'),
    (
      'a confidential auth method',
      'token_endpoint_auth_method',
      'client_secret_basic',
    ),
  ]) {
    test('refuses metadata with $label', () async {
      fetcher.metadata = _metadata(_clientId)..[field] = value;

      expect(await resolver.resolve(_clientId), isNull);
      expect(fetcher.calls, [Uri.parse(_clientId)]);
      expect(await repository.readClient(_clientId), isNull);
    });
  }

  test(
    'ChatGPT CIMD registers unverified only when it offers public client auth',
    () async {
      const supported = 'token_endpoint_auth_methods_supported';
      const method = 'token_endpoint_auth_method';
      final privateOnly = Map.of(chatGptMetadata)..remove(supported);
      for (final (label, metadata) in [
        ('private_key_jwt with no supported list', privateOnly),
        (
          'a list with only private_key_jwt',
          {
            ...chatGptMetadata,
            supported: ['private_key_jwt'],
          },
        ),
        (
          'a list with only client secret methods',
          {
            ...chatGptMetadata,
            method: 'client_secret_basic',
            supported: ['client_secret_basic', 'client_secret_post'],
          },
        ),
        (
          'a string instead of a list',
          {...chatGptMetadata, supported: 'none'},
        ),
        (
          'a list with non-string entries',
          {
            ...chatGptMetadata,
            supported: ['none', 1],
          },
        ),
      ]) {
        fetcher.metadata = metadata;
        expect(await resolver.resolve(chatGptClientId), isNull, reason: label);
        expect(
          await repository.readClient(chatGptClientId),
          isNull,
          reason: label,
        );
      }

      fetcher
        ..calls.clear()
        ..metadata = chatGptMetadata;
      final resolved = await resolver.resolve(chatGptClientId);
      // The public client must not require or fetch its advertised signing keys.
      expect(fetcher.calls, [Uri.parse(chatGptClientId)]);
      expect(resolved?.id, chatGptClientId);
      expect(resolved?.name, 'ChatGPT');
      expect(resolved?.redirectUris.matches(chatGptRedirect), isTrue);
      expect(resolved?.redirectUris.matches('$chatGptRedirect/other'), isFalse);
      expect(resolved?.verified, isFalse);
      expect(await repository.readClient(chatGptClientId), (
        id: chatGptClientId,
        kind: 'cimd',
        verified: false,
      ));
    },
  );

  test(
    'stores valid metadata from a non-allowlisted origin as unverified',
    () async {
      const logo = 'https://app.example/logo.png';
      fetcher
        ..metadata = (_metadata(_clientId)
          ..['logo_uri'] = logo
          ..['client_name'] = 'Claude')
        ..cacheControl = ['max-age=3600'];

      final resolved = await resolver.resolve(_clientId);
      expect(resolved?.id, _clientId);
      expect(resolved?.verified, isFalse);
      expect(await repository.readClient(_clientId), (
        id: _clientId,
        kind: 'cimd',
        verified: false,
      ));
      final persisted = await repository.readCachedCimdClient(
        _clientId,
        at: now,
      );
      expect(persisted?.name, 'Claude');
      expect(persisted?.logoUri, Uri.parse(logo));
      expect(persisted?.redirectUris.matches(_redirect), isTrue);
    },
  );

  for (final (name, id) in [
    ('Claude', _claude),
    ('Claude Code', _claudeCode),
  ]) {
    test('verifies metadata served by the allowlisted $name origin', () async {
      final resolved = await resolver.resolve(id);

      expect(resolved?.id, id);
      expect(resolved?.verified, isTrue);
      expect(await repository.readClient(id), (
        id: id,
        kind: 'cimd',
        verified: true,
      ));
    });
  }

  test(
    'an allowlisted URL loses verification when metadata comes from another origin',
    () async {
      fetcher.responseUrl = Uri.parse(_clientId);

      expect((await resolver.resolve(_claude))?.verified, isFalse);
      expect((await repository.readClient(_claude))?.verified, isFalse);
    },
  );

  for (final (maxAge, lifetime) in [
    (3600, const Duration(seconds: 3600)),
    (172800, const Duration(hours: 24)),
  ]) {
    test('reuses max-age=$maxAge for at most $lifetime', () async {
      fetcher
        ..cacheControl = ['max-age=$maxAge']
        ..metadata = (_metadata(_clientId)..['client_name'] = 'Original');
      expect((await resolver.resolve(_clientId))?.name, 'Original');

      now = now.add(lifetime - const Duration(seconds: 1));
      fetcher.metadata = _metadata(_clientId)..['client_name'] = 'Updated';
      final anotherResolver = CimdClientResolver(
        repository,
        fetcher,
        clock: () => now,
      );
      expect((await anotherResolver.resolve(_clientId))?.name, 'Original');
      expect(fetcher.calls, hasLength(1));

      now = now.add(const Duration(seconds: 2));
      expect((await anotherResolver.resolve(_clientId))?.name, 'Updated');
      expect(fetcher.calls, hasLength(2));
    });
  }

  test(
    'counts the HTTP Age header against the advertised cache lifetime',
    () async {
      fetcher
        ..cacheControl = ['max-age=3600']
        ..age = ['3599'];
      expect((await resolver.resolve(_clientId))?.id, _clientId);
      expect((await resolver.resolve(_clientId))?.id, _clientId);
      expect(fetcher.calls, hasLength(1));

      now = now.add(const Duration(seconds: 1));
      expect((await resolver.resolve(_clientId))?.id, _clientId);
      expect(fetcher.calls, hasLength(2));
    },
  );

  test(
    'the guarded TLS fetch refuses 65,537 bytes and accepts 1 KB at the same URL',
    () async {
      const id = 'https://example.test/client.json';
      const fixtures = 'test/agent/fetch/fixtures';
      const certificate = '$fixtures/tentura-guarded-fetch-test-cert.pem';
      final tls = SecurityContext()
        ..useCertificateChain(certificate)
        ..usePrivateKey('$fixtures/tentura-guarded-fetch-test-key.pem');
      final trust = SecurityContext()..setTrustedCertificates(certificate);
      final upstream = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        tls,
      );
      addTearDown(() => upstream.close(force: true));
      final metadata = jsonEncode(_metadata(id));
      var size = 65537;
      final paths = <String>[];
      upstream.listen((request) async {
        paths.add(request.uri.path);
        request.response
          ..headers.contentType = ContentType.json
          ..headers.set(HttpHeaders.cacheControlHeader, 'max-age=3600')
          ..contentLength = size
          ..write(metadata + (' ' * (size - metadata.length)));
        await request.response.close();
      });

      final guarded = GuardedFetcher(
        resolve: (_) async => [InternetAddress('93.184.216.34')],
        connectTcp: (_, _) =>
            RawSocket.startConnect(InternetAddress.loopbackIPv4, upstream.port),
        tlsContext: trust,
        totalTimeout: const Duration(seconds: 3),
      );
      final tlsResolver = CimdClientResolver(
        repository,
        GuardedCimdDocumentFetcher.withFetcher(guarded),
      );

      expect(
        await tlsResolver.resolve(id).timeout(const Duration(seconds: 4)),
        isNull,
      );
      expect(await repository.readClient(id), isNull);
      size = 1024;
      final resolved = await tlsResolver
          .resolve(id)
          .timeout(const Duration(seconds: 4));
      expect(resolved?.id, id);
      expect((await repository.readClient(id))?.verified, isFalse);
      expect(
        (await tlsResolver.resolve(id).timeout(const Duration(seconds: 4)))?.id,
        id,
      );
      expect(paths, ['/client.json', '/client.json']);
    },
  );
}

final class _RecordingFetcher implements CimdDocumentFetcher {
  final calls = <Uri>[];
  Map<String, Object?>? metadata;
  Uri? responseUrl;
  List<String> cacheControl = [];
  List<String> age = [];

  @override
  Future<CimdDocument> fetch(Uri url, {required int byteCap}) async {
    calls.add(url);
    return (
      bytes: utf8.encode(jsonEncode(metadata ?? _metadata(url.toString()))),
      url: responseUrl ?? url,
      cacheControl: cacheControl,
      age: age,
    );
  }
}
