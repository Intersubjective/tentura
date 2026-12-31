import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_system_settlement_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/closure_receipts_repository.dart';
import 'package:tentura_server/data/repository/closure_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/trust_ledger_repository.dart';
import 'package:tentura_server/data/repository/trust_publish_repository.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_case.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/domain/use_case/trust_publisher_case.dart';
import 'package:tentura_server/env.dart';

import 'plan_cases.dart';
import 'request_success_confirmation.dart';

/// The same settlement path for author actions and the actorless worker.
final class RequestSuccessPgStack {
  RequestSuccessPgStack(this.db, {MutatingUnitOfWorkPort? unitOfWork}) {
    final uow = unitOfWork ?? MutatingUnitOfWork(db);
    final settlement = AttentionSystemSettlementRepository(db);
    final attention = PlanCases(db, env).attention;
    final delivery = ClosureReceiptsRepository(db);
    final finalizer = ClosureFinalizeCase.create(
      unitOfWork: uow,
      closureRepository: closures,
      beaconRepository: beacons,
      trustLedger: TrustLedgerRepository(db),
      lifecycleEffects: effects,
      attentionSystemSettlement: settlement,
      trustPublisher: TrustPublisherCase(
        TrustPublishRepository(db),
        env: env,
        logger: logger,
      ),
      receipts: delivery,
      planAttention: attention,
      env: env,
      logger: logger,
    );
    closure = ClosureCase(
      unitOfWork: uow,
      closureRepository: closures,
      beaconRepository: beacons,
      commitmentRepository: CommitmentRepository(db),
      helpOfferRepository: HelpOfferRepository(db),
      hierarchyRepository: BeaconHierarchyRepository(db),
      lifecycleEffects: effects,
      attentionSystemSettlement: settlement,
      receipts: delivery,
      finalizer: finalizer,
      planAttention: attention,
      env: env,
      logger: logger,
    );
    sweep = ClosureFinalizeSweepCase(
      unitOfWork: uow,
      closureRepository: closures,
      finalizer: finalizer,
      env: env,
      logger: logger,
    );
  }

  final TenturaDb db;
  final env = Env(environment: Environment.test, planEnabled: true);
  final logger = Logger('RequestSuccessPgStack');
  late final beacons = BeaconRepository(db);
  late final closures = ClosureRepository(db);
  late final effects = BeaconLifecycleEffectsCase(
    BeaconHierarchyOutboxRepository(db),
    env: env,
    logger: logger,
  );
  late final ClosureCase closure;
  late final ClosureFinalizeSweepCase sweep;

  // Read through a fresh repository, not the instance that handled close.
  Future<SuccessConfirmation> confirmation(String id) =>
      readConfirmation(ClosureRepository(db), id);
}
