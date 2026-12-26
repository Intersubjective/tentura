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

  group('Telegram login settings', () {
    const idName = 'TELEGRAM_LOGIN_CLIENT_ID';
    const secretName = 'TELEGRAM_LOGIN_CLIENT_SECRET';
    const id = 'tg-id-7f3a91';
    const secret = 'tg-secret-c04d2e';

    for (final environment in [Environment.dev, Environment.prod]) {
      group('in $environment', () {
        test('are empty and Env starts when neither is set', () async {
          final result = await _readTelegramLogin(environment);
          expect(result, {'id': '', 'secret': ''});
        });

        test('are read from the environment when both are set', () async {
          final result = await _readTelegramLogin(
            environment,
            variables: {idName: id, secretName: secret},
          );
          expect(result, {'id': id, 'secret': secret});
        });

        for (final (variables, missing, present, value) in [
          ({idName: id}, secretName, idName, id),
          ({secretName: secret}, idName, secretName, secret),
          ({idName: '123456', secretName: '   '}, secretName, idName, '123456'),
          ({idName: '   ', secretName: secret}, idName, secretName, secret),
        ]) {
          final blank = variables.containsKey(missing) ? 'blank' : 'unset';
          test('refuse to start when $missing is $blank', () async {
            final result = await _readTelegramLogin(
              environment,
              variables: variables,
            );
            expect(
              result['error'],
              allOf(
                contains('$missing is required'),
                isNot(contains('$present is required')),
                isNot(contains(value)),
              ),
              reason: '$result',
            );
          });
        }
      });
    }

    test('are not validated in the test environment', () async {
      final result = await _readTelegramLogin(
        Environment.test,
        variables: {idName: id},
      );
      expect(result, {'id': id, 'secret': ''});
    });

    test('passed to the constructor win over the environment', () async {
      final result = await _readTelegramLogin(
        Environment.prod,
        variables: {idName: id, secretName: secret},
        arguments: {
          'telegramLoginClientId': 'passed-id',
          'telegramLoginClientSecret': 'passed-secret',
        },
      );
      expect(result, {'id': 'passed-id', 'secret': 'passed-secret'});
    });

    for (final variables in [
      {idName: id, secretName: secret},
      {idName: id},
    ]) {
      test(
        'passed as empty strings turn the feature off with '
        '${variables.length} variable(s) set',
        () async {
          final result = await _readTelegramLogin(
            Environment.prod,
            variables: variables,
            arguments: {
              'telegramLoginClientId': '',
              'telegramLoginClientSecret': '',
            },
          );
          expect(result, {'id': '', 'secret': ''});
        },
      );
    }

    test('are checked as passed to the constructor', () async {
      final result = await _readTelegramLogin(
        Environment.prod,
        arguments: {'telegramLoginClientId': id},
      );
      expect(result['error'], contains('$secretName is required'));
    });
  });

  group('Google sign-in startup check', () {
    test('requires the secret when the client id is set', () {
      expect(
        () => Env(
          environment: Environment.prod,
          serverUri: Uri.parse('https://tentura.test'),
          googleClientId: 'google-id',
          googleClientSecret: '',
          printEnv: false,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'GOOGLE_CLIENT_SECRET is required when GOOGLE_CLIENT_ID is set.',
          ),
        ),
      );
    });

    test('accepts a secret without a client id', () {
      expect(
        () => Env(
          environment: Environment.prod,
          serverUri: Uri.parse('https://tentura.test'),
          googleClientId: '',
          googleClientSecret: 'google-secret',
          printEnv: false,
        ),
        returnsNormally,
      );
    });
  });
}

/// Builds Env in a child process that sees exactly [variables].
Future<Map<String, Object?>> _readTelegramLogin(
  String environment, {
  Map<String, String> variables = const {},
  Map<String, String> arguments = const {},
}) async {
  final packageConfig = await Isolate.packageConfig;
  final result = await Process.run(
    Platform.resolvedExecutable,
    [
      '--packages=${packageConfig!.toFilePath()}',
      'test/support/telegram_login_env_probe.dart',
      environment,
      jsonEncode(arguments),
    ],
    environment: {
      'SERVER_NAME': 'https://tentura.test',
      'IMAGE_SERVER': 'https://tentura.test/images',
      ...variables,
    },
    includeParentEnvironment: false,
  ).timeout(const Duration(seconds: 25));
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return jsonDecode((result.stdout as String).trim().split('\n').last)
      as Map<String, Object?>;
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
