@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';

const _bootBudget = Duration(seconds: 40);
final _webWorkerListening = RegExp(r'web server listen \[127\.0\.0\.1:\d+\]');
final _taskWorkerStarted = RegExp('Task worker started at ');
const _userId = 'Unoisyboot0001';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_NOISY_WALL_BOOT_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_noisy_boot',
  );
  final skipReason = await pgSkipReason(target);

  group('Server startup without a noisy-wall variable', () {
    late DisposablePgWriterSession session;
    late Directory temp;
    late String kernel;

    setUpAll(() async {
      temp = await Directory.systemTemp.createTemp('noisy_boot_');
      kernel = '${temp.path}/server.dill';
      final compilation = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'kernel',
        'bin/tentura.dart',
        '-o',
        kernel,
      ]);
      expect(compilation.exitCode, 0, reason: '${compilation.stderr}');
      session = await setUpDisposablePgWriter(
        target: target,
        createPgmer2Extension: true,
      );
    });

    tearDownAll(() async {
      await tearDownDisposablePgWriter(session: session);
      await temp.delete(recursive: true);
    });

    test(
      'boots, creates no server-wide default and keeps a saved choice',
      () async {
        final writer = session.writer;
        // An already initialized graph, with no bulk reload: the local
        // MeritRank service is shared.
        await writer.execute('''
UPDATE public.trust_cutover_state
SET status = 'done', ban_walls_at = now()
WHERE id = 1
''');
        await writer.execute('''
CREATE OR REPLACE FUNCTION public.meritrank_init() RETURNS integer
LANGUAGE sql STABLE AS 'SELECT 0'
''');
        await writer.execute(
          'INSERT INTO public."user" (id, display_name, public_key) '
          "VALUES ('$_userId', 'Saved on', 'pk-noisy-boot')",
        );
        await writer.execute(
          'INSERT INTO public.user_trust_preference '
          "(user_id, noisy_wall_enabled) VALUES ('$_userId', true)",
        );

        await _bootUntilRunning(kernel, target);

        expect(
          await writer.execute(
            'SELECT value::text FROM public.trust_config '
            "WHERE key = 'noisy_wall_enabled'",
          ),
          isEmpty,
          reason: 'boot must not write a server-wide default',
        );
        final saved = await writer.execute(
          'SELECT noisy_wall_enabled FROM public.user_trust_preference '
          "WHERE user_id = '$_userId'",
        );
        expect(saved.single.single, isTrue);
      },
    );
  }, skip: skipReason);
}

/// Runs the real CLI with only the variables below until both workers report
/// startup, then stops and reaps it.
Future<void> _bootUntilRunning(
  String kernel,
  DisposablePgTarget target,
) async {
  final env = target.databaseEnv;
  final process = await Process.start(
    Platform.resolvedExecutable,
    [kernel],
    includeParentEnvironment: false,
    environment: {
      'ENVIRONMENT': 'dev',
      'SERVER_NAME': 'http://127.0.0.1',
      'IMAGE_SERVER': 'http://127.0.0.1',
      'HOST': '127.0.0.1',
      'PORT': '0',
      'WORKERS_COUNT': '1',
      'TASK_DELAY': '3600',
      'POSTGRES_HOST': env.pgHost,
      'POSTGRES_PORT': '${env.pgPort}',
      'POSTGRES_DBNAME': env.pgDatabase,
      'POSTGRES_USERNAME': env.pgUsername,
      'POSTGRES_PASSWORD': env.pgPassword,
    },
  );
  final output = StringBuffer();
  final ready = Completer<int?>();
  var webStarted = false;
  var taskStarted = false;
  final drained = Future.wait([
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) {
          output.writeln(line);
          webStarted |= _webWorkerListening.hasMatch(line);
          taskStarted |= _taskWorkerStarted.hasMatch(line);
          if (webStarted && taskStarted && !ready.isCompleted) ready.complete();
        }),
    process.stderr.transform(utf8.decoder).forEach(output.write),
  ]);
  int? exitCode;
  try {
    exitCode = await Future.any([process.exitCode, ready.future]).timeout(
      _bootBudget,
      onTimeout: () =>
          fail('Server neither exited nor started both workers.\n$output'),
    );
  } finally {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode.timeout(const Duration(seconds: 5));
    await drained.timeout(const Duration(seconds: 5));
  }
  expect(exitCode, isNull, reason: '$output');
}
