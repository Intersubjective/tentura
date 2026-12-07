@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_PROXY_RATE_LIMIT_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_proxy_rate_limit',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Connection writer;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    writer = session.writer;
  });
  setUp(() async => writer.execute('DELETE FROM public.oauth_rate_limit'));

  Future<void> expectRegistrationCountedFor({
    required String peer,
    required String trustedProxyCidrs,
    required String expectedIp,
    String? forwardedFor,
  }) async {
    // Env reads the process environment, so each probe owns its proxy config.
    final db = target.databaseEnv;
    final probe = await Process.start(
      Platform.resolvedExecutable,
      [
        'test/agent/rate_limit/oauth_peer_registration_probe.dart',
        peer,
        ?forwardedFor,
      ],
      environment: {
        'POSTGRES_HOST': db.pgHost,
        'POSTGRES_PORT': '${db.pgPort}',
        'POSTGRES_DBNAME': db.pgDatabase,
        'POSTGRES_USERNAME': db.pgUsername,
        'POSTGRES_PASSWORD': db.pgPassword,
        'TRUSTED_PROXY_CIDRS': trustedProxyCidrs,
      },
    );
    final stdout = probe.stdout.transform(utf8.decoder).join();
    final stderr = probe.stderr.transform(utf8.decoder).join();
    final exit = await probe.exitCode.timeout(
      const Duration(seconds: 40),
      onTimeout: () {
        probe.kill(ProcessSignal.sigkill);
        throw TimeoutException('OAuth registration probe did not exit');
      },
    );
    expect(exit, 0, reason: await stderr);
    expect(await stdout, contains('Registration HTTP 201'));
    expect(
      await writer.execute(
        'SELECT subject_key, count FROM public.oauth_rate_limit',
      ),
      [
        [expectedIp, 1],
      ],
      reason: 'The registration allowance must be charged to $expectedIp',
    );
  }

  test(
    'direct peers cannot supply a client address when no proxies are trusted',
    () async {
      await expectRegistrationCountedFor(
        peer: '203.0.113.9',
        trustedProxyCidrs: '',
        forwardedFor: '1.2.3.4',
        expectedIp: '203.0.113.9',
      );
    },
  );

  test(
    'only peers inside configured proxy networks can supply a forwarded address',
    () async {
      await expectRegistrationCountedFor(
        peer: '192.0.2.5',
        trustedProxyCidrs: '10.0.0.0/8',
        forwardedFor: '1.2.3.4',
        expectedIp: '192.0.2.5',
      );
    },
  );

  test(
    'a trusted proxy attributes registration to the rightmost untrusted hop',
    () async {
      await expectRegistrationCountedFor(
        peer: '10.0.0.1',
        trustedProxyCidrs: '10.0.0.0/8',
        forwardedFor: '198.51.100.7, 10.0.0.5',
        expectedIp: '198.51.100.7',
      );
      await writer.execute('DELETE FROM public.oauth_rate_limit');
      await expectRegistrationCountedFor(
        peer: '10.0.0.1',
        trustedProxyCidrs: '10.0.0.0/8',
        forwardedFor: '192.0.2.6, 198.51.100.7, 10.0.0.5',
        expectedIp: '198.51.100.7',
      );
    },
  );

  test(
    'a request without forwarded addresses is counted against the socket peer',
    () async {
      await expectRegistrationCountedFor(
        peer: '203.0.113.9',
        trustedProxyCidrs: '10.0.0.0/8',
        expectedIp: '203.0.113.9',
      );
    },
  );
}
