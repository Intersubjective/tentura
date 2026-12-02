import 'package:injectable/injectable.dart' show Environment;
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:test/test.dart';

import 'session_database_di_harness.dart';
import 'smoke_env.dart';
import 'test_di.config.dart' show GetItInjectableX;

enum LockStepPath {
  accept,
  merge,
  manualLink,
  unmerge,
  block,
  delivery,
  tag,
  anchor,
  import,
  erasure,
  tie,
  signup,
  votes,
  ledger,
}

LockStepPath pathForLockStep(String point) =>
    LockStepPath.values.asNameMap()[point.split('.').first] ??
    fail('No write path matches lock step $point.');

LockStepHook? resolveLockStepHook() => getIt.maybeGet<LockStepHook>();

T requireLockStepHook<T extends LockStepHook>(
  LockStepHook? hook, {
  required String graph,
}) {
  if (hook is! T || hook.runtimeType != T) {
    fail('$graph must supply $T, got ${hook?.runtimeType}.');
  }
  return hook;
}

Future<void> configureLockStepTestGraph() async {
  getIt.initTestMocks(environment: Environment.test);
  await configureSessionDatabaseTestGraph(smokeTestEnv());
}

Future<void> resetLockStepGraph() async {
  getIt.skipDoubleRegistration = false;
  await getIt.reset();
}
