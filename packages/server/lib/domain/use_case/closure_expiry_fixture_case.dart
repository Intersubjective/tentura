import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/beacon_kind_policy.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';

import 'closure_finalize_sweep_case.dart';

/// Moves a live Request deadline forward for QA, then runs the real sweep.
final class ClosureExpiryFixtureCase {
  const ClosureExpiryFixtureCase(this._closures, this._sweep);

  final ClosureRepositoryPort _closures;
  final ClosureFinalizeSweepCase _sweep;

  Future<void> run(String beaconId) => _expireAndSweep(beaconId);

  Future<void> runAsAuthor({
    required String beaconId,
    required String authorId,
    required BeaconRepositoryPort beacons,
    required MutatingUnitOfWorkPort unitOfWork,
  }) => _expireAndSweep(
    beaconId,
    writeUnderLock: (expire) => unitOfWork.run<void>(
      actorUserId: authorId,
      action: () async {
        // Match lifecycle writers: take the closure advisory lock before
        // the Request row lock, then authorize against the locked snapshot.
        await _closures.lockRequest(beaconId);
        await beacons.runInBeaconStateTransaction(
          beaconId: beaconId,
          userId: authorId,
          fn: (locked) async {
            BeaconKindPolicy.requireRequest(locked);
            if (locked.author.id != authorId) {
              throw const ClosureException.notAuthor();
            }
            await expire();
          },
        );
      },
    ),
  );

  Future<void> _expireAndSweep(
    String beaconId, {
    Future<void> Function(Future<void> Function())? writeUnderLock,
  }) async {
    Future<void> expire() => _closures.expireLiveEpoch(beaconId);
    if (writeUnderLock == null) {
      await expire();
    } else {
      await writeUnderLock(expire);
    }
    // The sweep must see the committed deadline and take its own locks.
    await _sweep.runDue();
  }
}
