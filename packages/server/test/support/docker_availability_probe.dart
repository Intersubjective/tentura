// Child-process entry point for `pg_required_mode_test.dart`: reports whether
// `IsolatedHasuraSession.isDockerAvailable()` returns or throws (with the
// argument `evidence`, `evidenceSkipReason()` instead), so the test can run it
// with a PATH that has no `docker` binary.
import 'isolated_hasura_session.dart';

Future<void> main(List<String> args) async {
  try {
    final result = args.contains('evidence')
        ? await IsolatedHasuraSession.evidenceSkipReason('the app read')
        : await IsolatedHasuraSession.isDockerAvailable();
    print('returned:$result');
  } on Object catch (e) {
    print('threw:$e');
  }
}
