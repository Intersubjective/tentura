import 'dart:async';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:fake_async/fake_async.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/port/trust_publish_port.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:tentura_server/domain/use_case/trust_publisher_case.dart';
import 'package:tentura_server/env.dart';

class _Tasks implements TaskRepositoryPort {
  @override
  Future<T?> acquire<T extends TaskEntity>() async => null;

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _Images implements ImageRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _Outbox implements NotificationOutboxRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _Digest implements EmailDigestCase {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _CountingPort implements TrustPublishPort {
  int cutoverChecks = 0;

  @override
  Future<bool> cutoverPending() async {
    cutoverChecks++;
    return true; // stop the run right after the gate
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

Env _env() => Env(
  environment: Environment.test,
  publicOrigin: 'https://t.example',
  unsubscribeSigningSecret: 'secret',
  taskOnEmptyDelay: const Duration(milliseconds: 1),
);

TaskWorkerCase _worker(
  TrustPublisherCase publisher, {
  required DateTime Function() clock,
}) => TaskWorkerCase(
  _Images(),
  _Tasks(),
  _Digest(),
  _Outbox(),
  trustPublisher: publisher,
  env: _env(),
  logger: Logger('test'),
  clock: clock,
);

void main() {
  group('production DI registration', () {
    late List<Annotation> publisherAnnotations;
    late List<Annotation> portImplAnnotations;

    setUpAll(() {
      publisherAnnotations = [];
      portImplAnnotations = [];
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) => !f.path.endsWith('.config.dart'));
      for (final f in files) {
        final unit = parseString(
          content: f.readAsStringSync(),
          throwIfDiagnostics: false,
        ).unit;
        for (final d in unit.declarations.whereType<ClassDeclaration>()) {
          final name = d.namePart.typeName.lexeme;
          if (name == 'TrustPublisherCase') {
            publisherAnnotations.addAll(d.metadata);
          }
          final implementsPort =
              d.implementsClause?.interfaces.any(
                (t) => t.name.lexeme == 'TrustPublishPort',
              ) ??
              false;
          if (implementsPort) portImplAnnotations.addAll(d.metadata);
        }
      }
    });

    test('TrustPublisherCase is an injectable registration', () {
      final names = publisherAnnotations.map((a) => a.name.name).toSet();
      expect(
        names.intersection({'Singleton', 'LazySingleton', 'Injectable'}),
        isNotEmpty,
      );
    });

    test('TrustPublishPort is registered for dev, prod and test', () {
      final registrations = portImplAnnotations
          .where((a) => a.arguments.toString().contains('as: TrustPublishPort'))
          .map((a) => a.arguments.toString())
          .toList();
      expect(registrations, isNotEmpty);
      final all = registrations.join();
      expect(all, contains('Environment.dev'));
      expect(all, contains('Environment.prod'));
      expect(all, contains('Environment.test'));
    });
  });

  // Fake time: the worker's idle timer and its clock both come from
  // fakeAsync, so the counts below do not depend on how fast the machine runs
  // the ticks.
  group('TaskWorkerCase publisher job', () {
    test('runs at tick cadence of 10 s: once in the first moments', () {
      fakeAsync((async) {
        final port = _CountingPort();
        final worker = _worker(
          TrustPublisherCase(port, env: _env(), logger: Logger('test')),
          clock: async.getClock(DateTime.utc(2026)).now,
        );

        unawaited(worker.run());
        // About 150 ticks (1 ms idle delay): the cadence allows one run.
        async.elapse(const Duration(milliseconds: 150));
        expect(port.cutoverChecks, 1);

        async.elapse(const Duration(seconds: 10));
        expect(port.cutoverChecks, 2);

        unawaited(worker.dispose());
        async.flushTimers();
      });
    });

    test('nudge makes the next worker tick run the publisher again', () {
      fakeAsync((async) {
        final port = _CountingPort();
        final publisher = TrustPublisherCase(
          port,
          env: _env(),
          logger: Logger('test'),
        );
        final worker = _worker(
          publisher,
          clock: async.getClock(DateTime.utc(2026)).now,
        );

        unawaited(worker.run());
        async.elapse(const Duration(milliseconds: 100));
        expect(port.cutoverChecks, 1);

        publisher.nudge();
        async.elapse(const Duration(milliseconds: 100));
        expect(port.cutoverChecks, 2);

        unawaited(worker.dispose());
        async.flushTimers();
      });
    });
  });
}
