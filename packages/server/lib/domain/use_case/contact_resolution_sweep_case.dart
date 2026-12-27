import 'dart:math';

import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';

import '_use_case_base.dart';

/// Resolves forwards still unanswered after their deadline, telling apart
/// opened and silent, passed over and no evidence. It writes the private
/// outcome only: silence is not trust evidence.
///
/// Each chunk is claimed and resolved in one bounded transaction, so a failed
/// chunk is retried whole. A run loops chunk by chunk until the backlog is
/// empty or its row/time budget is spent.
@Singleton(order: 3)
final class ContactResolutionSweepCase extends UseCaseBase {
  ContactResolutionSweepCase({
    required MutatingUnitOfWorkPort unitOfWork,
    required ForwardEdgeRepositoryPort forwardEdgeRepository,
    required super.env,
    required super.logger,
  }) : _uow = unitOfWork,
       _forwardEdges = forwardEdgeRepository;

  final MutatingUnitOfWorkPort _uow;
  final ForwardEdgeRepositoryPort _forwardEdges;

  Future<void> runDue() async {
    final batchSize = env.contactResolutionBatchSize;
    final rowBudget = env.contactResolutionRunRowBudget;
    final timeBudget = env.contactResolutionRunTimeBudget;
    final stopwatch = Stopwatch()..start();
    var processed = 0;
    try {
      while (processed < rowBudget && stopwatch.elapsed < timeBudget) {
        final limit = min(batchSize, rowBudget - processed);
        final claimed = await _uow.run<int>(
          action: () => _forwardEdges.resolveDueContacts(limit: limit),
        );
        processed += claimed;
        if (claimed < limit) break;
      }
    } catch (e, s) {
      logger.severe('contact resolution sweep failed', e, s);
    }
  }
}
