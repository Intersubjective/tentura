import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/beacon_kind_policy.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';

import 'closure_case.dart';
import 'closure_finalize_sweep_case.dart';

enum ClosureFixtureMode { lapse, earlyClose }

/// Ages a live Request epoch for QA, or expires it through the real sweep.
final class ClosureExpiryFixtureCase {
  const ClosureExpiryFixtureCase(this._closures, this._sweep);

  final ClosureRepositoryPort _closures;
  final ClosureFinalizeSweepCase _sweep;

  Future<void> run(String beaconId) =>
      _apply(beaconId, ClosureFixtureMode.lapse);

  Future<void> runAsAuthor({
    required String beaconId,
    required String authorId,
    required ClosureFixtureMode mode,
    required BeaconRepositoryPort beacons,
    required MutatingUnitOfWorkPort unitOfWork,
  }) => _apply(
    beaconId,
    mode,
    writeUnderLock: (write) => unitOfWork.run<void>(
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
            await write();
          },
        );
      },
    ),
  );

  Future<void> _apply(
    String beaconId,
    ClosureFixtureMode mode, {
    Future<void> Function(Future<void> Function())? writeUnderLock,
  }) async {
    Future<void> write() async {
      switch (mode) {
        case ClosureFixtureMode.lapse:
          await _closures.expireLiveEpoch(beaconId);
        case ClosureFixtureMode.earlyClose:
          if (!await _closures.ageLiveEpoch(
            beaconId,
            ClosureCase.closeNowGrace,
          )) {
            throw const ClosureException.wrongStatus();
          }
      }
    }

    if (writeUnderLock == null) {
      await write();
    } else {
      await writeUnderLock(write);
    }
    if (mode == ClosureFixtureMode.lapse) {
      // The sweep must see the committed deadline and take its own locks.
      await _sweep.runDue();
    }
  }
}
