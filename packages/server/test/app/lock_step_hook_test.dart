import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:tentura_server/data/service/lock_step_hook.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:test/test.dart';

import '../support/lock_step_hook_contract.dart';
import '../support/mocks/barrier_lock_step_hook.dart';
import '../support/session_database_di_harness.dart';
import '../support/smoke_env.dart';
import '../support/test_di.config.dart' show GetItInjectableX;

void main() {
  group('Lock step names', () {
    test(
      'the registry lists all write path names and the three specified steps',
      () {
        expect(
          LockStepHook.points,
          containsAll([
            'accept.afterClaim',
            'merge.afterScope',
            'block.afterCleanup',
          ]),
        );
        expect(
          LockStepHook.points.map(pathForLockStep).toSet(),
          unorderedEquals(LockStepPath.values),
        );
      },
    );

    test('each name is unique and identifies a path and a completed step', () {
      const names = LockStepHook.points;
      expect(names, isNotEmpty, reason: 'The hook must publish its registry.');
      expect(names, unorderedEquals(names.toSet()));
      expect(
        names,
        everyElement(matches(r'^[^\s.]+\.[^\s.]+$')),
      );
    });
  });

  group('Lock step hook bindings', () {
    setUp(() {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
    });
    tearDown(resetLockStepGraph);

    for (final environment in [Environment.dev, Environment.prod]) {
      test(
        '$environment resolves a no-op that returns at every point',
        () async {
          await configureSessionDatabaseTestGraph(
            environment == Environment.dev ? smokeDevEnv() : smokeProdEnv(),
          );
          final hook = requireLockStepHook<NoopLockStepHook>(
            resolveLockStepHook(),
            graph: environment,
          );

          const names = LockStepHook.points;
          expect(names, isNotEmpty);
          for (final point in names) {
            // A no-op needs only a microtask, even when called at a valid point.
            final returnedBeforeNextEvent = await Future.any([
              hook.pause(point).then((_) => true),
              Future(() => false),
            ]).timeout(const Duration(seconds: 1));
            expect(returnedBeforeNextEvent, isTrue, reason: point);
          }
        },
      );
    }

    test('test resolves the barrier through the same port', () async {
      await configureLockStepTestGraph();
      requireLockStepHook<BarrierLockStepHook>(
        resolveLockStepHook(),
        graph: Environment.test,
      );
    });

    test('the test initializer itself supplies the barrier', () {
      final testOnly = GetIt.asNewInstance()
        ..registerSingleton<Logger>(Logger.root);
      addTearDown(testOnly.reset);
      testOnly.initTestMocks(environment: Environment.test);

      expect(testOnly.maybeGet<LockStepHook>(), isA<BarrierLockStepHook>());
    });

    test(
      'an armed point resumes independently of another armed point',
      () async {
        await configureLockStepTestGraph();
        final barrier = requireLockStepHook<BarrierLockStepHook>(
          resolveLockStepHook(),
          graph: Environment.test,
        );
        const points = ['accept.afterClaim', 'block.afterCleanup'];
        const limit = Duration(seconds: 1);
        final armed = <String>{};
        final completed = <String>[];
        final calls = <String, Future<void>>{};

        void release(String point) {
          if (armed.remove(point)) barrier.release(point);
        }

        try {
          for (final point in points) {
            barrier.arm(point);
            armed.add(point);
            calls[point] = barrier.pause(point).whenComplete(() {
              completed.add(point);
            })..ignore();
          }
          await Future.wait(
            points.map(barrier.waitUntilReached),
          ).timeout(limit);
          expect(completed, isEmpty);

          release(points.last);
          await calls[points.last]!.timeout(limit);
          await Future<void>(() {});
          expect(completed, [points.last]);

          release(points.first);
          await calls[points.first]!.timeout(limit);
          expect(completed, points.reversed);
        } finally {
          points.forEach(release);
          await Future.wait(calls.values).timeout(limit);
        }
      },
    );
  });

  test(
    'the domain declares the hook and both implementations stay outside it',
    () {
      final port = File('lib/domain/port/lock_step_hook.dart').absolute;
      final source = port.readAsStringSync();
      expect(source, matches(r'\bclass LockStepHook\b'));
      final directives = RegExp(
        r'^\s*(?:import|export)\b[^;]+;',
        multiLine: true,
      );
      final dependencyPaths = directives
          .allMatches(source)
          .expand(
            (directive) =>
                _importUris(source.substring(directive.start, directive.end)),
          )
          .map(port.uri.resolve)
          .map((uri) => uri.path);
      expect(
        dependencyPaths,
        isNot(contains(matches('(?:^tentura_server/|/lib/)(?:data|api)/'))),
      );

      final adapterSource = File(
        'lib/data/service/lock_step_hook.dart',
      ).readAsStringSync();
      expect(adapterSource, contains('class NoopLockStepHook'));
      final barrierSource = File(
        'test/support/mocks/barrier_lock_step_hook.dart',
      ).readAsStringSync();
      expect(barrierSource, contains('class BarrierLockStepHook'));
      expect(const NoopLockStepHook(), isA<LockStepHook>());
      expect(BarrierLockStepHook(), isA<LockStepHook>());
    },
  );
}

Iterable<String> _importUris(String directive) sync* {
  for (final literal in RegExp('''['"][^'"]+['"]''').allMatches(directive)) {
    yield directive.substring(literal.start + 1, literal.end - 1);
  }
}
