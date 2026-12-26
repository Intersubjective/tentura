// Child-process entry point for `pg_required_mode_test.dart`: reports whether
// `IsolatedHasuraSession.isDockerAvailable()` returns or throws (with the
// argument `evidence`, `evidenceSkipReason()` instead; with `skip`,
// `skipReasonWithoutDocker()`), so the test can run it with a PATH that has no
// `docker` binary. With `start`, it starts a session, so that
// `pg_shards_hasura_ci_test.dart` can see which image a fake `docker` is asked
// to run.
import 'package:injectable/injectable.dart' show Environment;
import 'package:tentura_server/env.dart';

import 'isolated_hasura_session.dart';

Future<void> main(List<String> args) async {
  try {
    final result = switch (args.firstOrNull) {
      'evidence' => await IsolatedHasuraSession.evidenceSkipReason(
        'the app read',
      ),
      'skip' => await IsolatedHasuraSession.skipReasonWithoutDocker(),
      'start' => await IsolatedHasuraSession.start(
        databaseEnv: Env(
          environment: Environment.test,
          pgHost: '127.0.0.1',
          pgPassword: 'password',
          printEnv: false,
          isDebugModeOn: false,
        ),
        jwtPublicPem: 'unused',
      ),
      _ => await IsolatedHasuraSession.isDockerAvailable(),
    };
    print('returned:$result');
  } on Object catch (e) {
    print('threw:$e');
  }
}
