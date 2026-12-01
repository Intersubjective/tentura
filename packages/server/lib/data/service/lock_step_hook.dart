import 'dart:async';

import 'package:injectable/injectable.dart';

import '../../domain/port/lock_step_hook.dart';

@LazySingleton(as: LockStepHook, env: [Environment.dev, Environment.prod])
final class NoopLockStepHook implements LockStepHook {
  const NoopLockStepHook();

  @override
  Future<void> pause(String point) async {}
}

@LazySingleton(as: LockStepHook, env: [Environment.test])
final class BarrierLockStepHook implements LockStepHook {
  final _armed = <String, _Pause>{};

  void arm(String point) {
    if (!LockStepHook.points.contains(point)) {
      throw ArgumentError.value(point, 'point', 'Unknown lock step');
    }
    if (_armed.containsKey(point)) throw StateError('Already armed: $point');
    _armed[point] = _Pause();
  }

  Future<void> waitUntilReached(String point) {
    final pause = _armed[point];
    if (pause == null) throw StateError('Point is not armed: $point');
    return pause.reached.future;
  }

  void release(String point) {
    final pause = _armed.remove(point);
    if (pause == null) throw StateError('Point is not armed: $point');
    pause.released.complete();
  }

  @override
  Future<void> pause(String point) async {
    final pause = _armed[point];
    // Each arm belongs to the first transaction that reaches this point.
    if (pause == null || pause.reached.isCompleted) return;
    pause.reached.complete();
    await pause.released.future;
  }
}

final class _Pause {
  final reached = Completer<void>();
  final released = Completer<void>();
}
