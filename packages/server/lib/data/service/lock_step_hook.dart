import 'package:injectable/injectable.dart';

import '../../domain/port/lock_step_hook.dart';

@LazySingleton(as: LockStepHook, env: [Environment.dev, Environment.prod])
final class NoopLockStepHook implements LockStepHook {
  const NoopLockStepHook();

  @override
  Future<void> pause(String point) async {}
}
