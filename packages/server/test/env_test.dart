import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:injectable/injectable.dart' show Environment;
import 'package:test/test.dart';

import 'package:tentura_server/env.dart';

import 'support/image_upload_acl_probe.dart';

void main() {
  for (final endpoint in ['nyc3.digitaloceanspaces.com', 'minio:9000']) {
    test('uploads default to non-public ACLs on $endpoint', () async {
      final acls = await readDefaultImageAcl([endpoint]);
      expect(acls.single, anyOf('private', isNull));
    }, timeout: const Timeout(Duration(minutes: 1)));
  }

  test('defaults to the published assistant addendum version', () {
    final env = Env(agentTermsVersion: '');
    expect(env.agentTermsVersion, '2026-12-16-r6');
  });

  group('Auth revocation cache TTL', () {
    test('defaults to at most 30 seconds in production', () async {
      final result = await _readRevocationCacheTtl(Environment.prod);
      expect(
        result,
        containsPair(
          'microseconds',
          inInclusiveRange(0, const Duration(seconds: 30).inMicroseconds),
        ),
      );
    });

    test('reads the TTL override in seconds from the environment', () async {
      final result = await _readRevocationCacheTtl(
        Environment.prod,
        overrideSeconds: 7,
      );
      expect(
        result,
        containsPair('microseconds', const Duration(seconds: 7).inMicroseconds),
      );
    });

    test('disables the cache by default in the test environment', () async {
      final result = await _readRevocationCacheTtl(Environment.test);
      expect(result, containsPair('microseconds', 0));
    });
  });

  group('resolveServerEnvironment', () {
    test('enables dev only for an explicit dev value', () {
      expect(resolveServerEnvironment(Environment.dev), Environment.dev);
    });

    test('fails closed to prod for missing or unexpected values', () {
      expect(resolveServerEnvironment(null), Environment.prod);
      expect(resolveServerEnvironment(''), Environment.prod);
      expect(resolveServerEnvironment(Environment.prod), Environment.prod);
      expect(resolveServerEnvironment(Environment.test), Environment.prod);
      expect(resolveServerEnvironment('staging'), Environment.prod);
    });
  });

  group('resolveRealtimeActorEchoEnabled', () {
    test('defaults to actor-account convergence', () {
      expect(resolveRealtimeActorEchoEnabled(null), isTrue);
      expect(resolveRealtimeActorEchoEnabled(''), isTrue);
      expect(resolveRealtimeActorEchoEnabled('true'), isTrue);
    });

    test('only an explicit false activates compatibility filtering', () {
      expect(resolveRealtimeActorEchoEnabled('false'), isFalse);
      expect(resolveRealtimeActorEchoEnabled(' FALSE '), isFalse);
      expect(resolveRealtimeActorEchoEnabled('unexpected'), isTrue);
    });
  });

  group('resolveAttentionV1ShadowEnabled', () {
    test('defaults off and accepts only explicit true', () {
      expect(resolveAttentionV1ShadowEnabled(null), isFalse);
      expect(resolveAttentionV1ShadowEnabled('false'), isFalse);
      expect(resolveAttentionV1ShadowEnabled('unexpected'), isFalse);
      expect(resolveAttentionV1ShadowEnabled(' TRUE '), isTrue);
    });
  });

  group('isFcmConfigured', () {
    test('false when all three server creds are empty', () {
      final env = Env(
        fbProjectId: '',
        fbClientEmail: '',
        fbPrivateKey: '',
      );
      expect(env.isFcmConfigured, isFalse);
      expect(
        env.missingFcmServerCreds,
        ['FB_PROJECT_ID', 'FB_CLIENT_EMAIL', 'FB_PRIVATE_KEY'],
      );
    });

    test('true when all three server creds are set', () {
      final env = Env(
        fbProjectId: 'tentura-dev',
        fbClientEmail: 'firebase@tentura-dev.iam.gserviceaccount.com',
        fbPrivateKey:
            '-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----',
      );
      expect(env.isFcmConfigured, isTrue);
      expect(env.missingFcmServerCreds, isEmpty);
    });

    test('false when only project id is set', () {
      final env = Env(
        fbProjectId: 'tentura-dev',
        fbClientEmail: '',
        fbPrivateKey: '',
      );
      expect(env.isFcmConfigured, isFalse);
      expect(
        env.missingFcmServerCreds,
        ['FB_CLIENT_EMAIL', 'FB_PRIVATE_KEY'],
      );
    });

    test('false when project id is whitespace only', () {
      final env = Env(
        fbProjectId: '   ',
        fbClientEmail: 'e@example.com',
        fbPrivateKey: 'key',
      );
      expect(env.isFcmConfigured, isFalse);
      expect(env.missingFcmServerCreds, ['FB_PROJECT_ID']);
    });
  });

  group('pgPoolSettings', () {
    test('honors the configured maxConnectionCount', () {
      final env = Env(maxConnectionCount: 20, maxConnectionAge: 600);
      expect(env.pgMaxConnectionCount, 20);
      expect(env.pgPoolSettings.maxConnectionCount, 20);
      expect(env.pgPoolSettings.maxConnectionAge, const Duration(seconds: 600));
    });

    test('defaults maxConnectionAge to 12h', () {
      final env = Env();
      expect(env.pgMaxConnectionAge, 43200);
      expect(
        env.pgPoolSettings.maxConnectionAge,
        const Duration(seconds: 43200),
      );
    });
  });
}

Future<Map<String, Object?>> _readRevocationCacheTtl(
  String environment, {
  int? overrideSeconds,
}) async {
  final packageConfig = await Isolate.packageConfig;
  final result = await Process.run(
    Platform.resolvedExecutable,
    [
      '--packages=${packageConfig!.toFilePath()}',
      'test/support/auth_revocation_env_probe.dart',
      environment,
    ],
    environment: {
      if (overrideSeconds != null)
        'AUTH_REVOCATION_CACHE_TTL_SECONDS': overrideSeconds.toString(),
    },
    includeParentEnvironment: false,
  ).timeout(const Duration(seconds: 15));
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return jsonDecode(result.stdout as String) as Map<String, Object?>;
}
