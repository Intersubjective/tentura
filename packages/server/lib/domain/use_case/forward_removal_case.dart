import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/contact_outcome.dart';
import 'package:tentura_server/domain/entity/forward_removal.dart';
import 'package:tentura_server/domain/port/forward_removal_port.dart';

import '_use_case_base.dart';

/// Removing a forwarded item from one's own Activity, «Not for me» and Undo.
/// Unlike «Can't help» (`ForwardCase.cantHelp`) none of it tells anybody.
@Singleton(order: 2)
final class ForwardRemovalCase extends UseCaseBase {
  ForwardRemovalCase(
    this._removals, {
    required super.env,
    required super.logger,
  });

  final ForwardRemovalPort _removals;

  Future<ForwardRemoval> remove({
    required String userId,
    required String beaconId,
    String? privateNote,
  }) => _removals.remove(
    userId: userId,
    beaconId: beaconId,
    reason: ContactOutcome.removed,
    privateNote: privateNote,
  );

  Future<ForwardRemoval> removeAsNotForMe({
    required String userId,
    required String beaconId,
  }) => _removals.remove(
    userId: userId,
    beaconId: beaconId,
    reason: ContactOutcome.notForMe,
  );

  Future<ForwardRemoval?> markNotForMe({
    required String userId,
    required String decisionId,
  }) => _removals.markNotForMe(userId: userId, decisionId: decisionId);

  Future<bool> undo({required String userId, required String decisionId}) =>
      _removals.undo(userId: userId, decisionId: decisionId);

  Future<bool> returnToInbox({
    required String userId,
    required String beaconId,
  }) => _removals.returnToInbox(userId: userId, beaconId: beaconId);
}
