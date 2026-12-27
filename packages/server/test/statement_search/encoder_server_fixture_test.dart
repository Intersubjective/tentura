/// The clean-exit check of `EncoderServer`, against stand-in processes that
/// behave like a server which lost part of its shutdown.
@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import 'encoder_server_fixture.dart';

void main() {
  // Names a database for the environment of the process; nothing opens it.
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CLEAN_EXIT_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_clean_exit',
    useDevBindings: true,
  );

  Future<EncoderServer> exiting(int code, List<String> stopped) async {
    final directory = await Directory.systemTemp.createTemp('clean_exit_');
    addTearDown(() => directory.delete(recursive: true));
    return EncoderServer.launch(
      [
        '/bin/bash',
        '-c',
        [
          'echo "server said something first"',
          for (final worker in stopped)
            'echo "$worker stoped at 2000-01-01 00:00:00.000Z"',
          'exit $code',
        ].join('; '),
      ],
      target,
      directory: directory,
    );
  }

  Matcher failsShowing(String output) => throwsA(
    isA<TestFailure>().having(
      (failure) => failure.message,
      'message',
      contains(output),
    ),
  );

  group('A clean exit of the server', () {
    test(
      'is an exit code of zero after every worker reported its stop',
      () async {
        final server = await exiting(0, probedWorkers);
        await server.expectCleanExit();
      },
      skip: Platform.isLinux ? false : 'Requires bash.',
    );

    for (final missing in ['Worker #0', 'Worker #1', 'Task worker']) {
      test('is not reported when $missing never wrote its stop line', () async {
        final server = await exiting(0, [
          for (final worker in probedWorkers)
            if (worker != missing) worker,
        ]);
        await expectLater(
          server.expectCleanExit(),
          failsShowing('server said something first'),
        );
      }, skip: Platform.isLinux ? false : 'Requires bash.');
    }

    test('is not reported for a non-zero exit code', () async {
      final server = await exiting(1, probedWorkers);
      await expectLater(
        server.expectCleanExit(),
        failsShowing('server said something first'),
      );
    }, skip: Platform.isLinux ? false : 'Requires bash.');
  });
}
