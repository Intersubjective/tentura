import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import '../../../support/burst_coalescer_test_timing.dart';
import '../../../support/statement_app_harness.dart';
import 'dashboard_projection_binding.dart';

/// An independent count, with no Field, Dashboard events, or event cubit.
class _Projection {
  final shown = <int>[];
  final calls = <({String viewer, Completer<int> answer})>[];
  late final controls = productionProjectionFactory()<int>(
    accountA.id,
    _count,
    shown.add,
  );

  Future<int> _count(String viewer) {
    final answer = Completer<int>();
    calls.add((viewer: viewer, answer: answer));
    return answer.future;
  }
}

/// Boot the actual client services but never navigate to the Field. Advance
/// the widget test's virtual clock, including delivery of async hints.
void _projectionTest(
  String description,
  Future<void> Function(_Projection, Future<void> Function()) check,
) {
  statementTest(description, (tester, app) async {
    Future<void> drain() async {
      await tester.pump();
      await tester.pump(burstCoalescerSettleTimeout);
      await tester.pump();
    }

    await check(_Projection(), drain);
  });
}

void main() {
  group('An independent Dashboard count projection', () {
    _projectionTest('each burst reads and publishes exactly once', (
      projection,
      drain,
    ) async {
      final controls = projection.controls;
      for (var burst = 1; burst <= 2; burst++) {
        for (var i = 0; i < 20; i++) {
          controls.hint();
        }
        await drain();
        expect(projection.calls, hasLength(burst));
        expect(projection.calls.last.viewer, accountA.id);
        projection.calls.last.answer.complete(10 + burst);
        await drain();
        expect(projection.calls, hasLength(burst));
        expect(projection.shown, [11, if (burst == 2) 12]);
      }
      controls.close();
    });

    _projectionTest('an explicit reload supersedes an unfinished hint read', (
      projection,
      drain,
    ) async {
      final controls = projection.controls;
      controls.hint();
      await drain();
      final earlier = projection.calls.single.answer;
      // An explicit replacement, not another hint in the same burst.
      controls.reload();
      await drain();
      expect(projection.calls, hasLength(2));
      projection.calls.last.answer.complete(22);
      await drain();
      expect(projection.shown, [22]);
      earlier.complete(21);
      await drain();
      expect(projection.shown, isNot(contains(21)));
      expect(projection.shown, [22]);
      controls.close();
    });

    _projectionTest(
      'switching viewers fences the old count but allows the new one',
      (projection, drain) async {
        final controls = projection.controls;
        controls.hint();
        await drain();
        final old = projection.calls.single;
        expect(old.viewer, accountA.id);
        controls.switchAccount(accountB.id);
        old.answer.complete(31);
        await drain();
        expect(projection.shown, isEmpty);
        if (projection.calls.length == 1) controls.hint();
        await drain();
        expect(projection.calls.last.viewer, accountB.id);
        projection.calls.last.answer.complete(32);
        await drain();
        expect(projection.shown, [32]);
        controls.close();
      },
    );

    _projectionTest(
      'closing with an explicit read pending prevents late publication',
      (projection, drain) async {
        final controls = projection.controls;
        controls.hint();
        await drain();
        projection.calls.single.answer.complete(41);
        await drain();
        expect(projection.shown, [41]);
        controls.reload();
        await drain();
        expect(projection.calls, hasLength(2));
        controls.close();
        projection.calls.last.answer.complete(42);
        await drain();
        expect(projection.shown, [41]);
      },
    );
  });
}
