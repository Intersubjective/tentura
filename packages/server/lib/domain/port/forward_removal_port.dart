import '../entity/contact_outcome.dart';
import '../entity/forward_removal.dart';

/// The recipient's private removals of forwarded items, one per person and
/// item at a time. Every method is one transaction of [ContactOutcome] marks,
/// inbox state and Activity, and throws `IdNotFoundException` when the viewer
/// has nothing here to act on.
abstract interface class ForwardRemovalPort {
  /// Records [reason] on the active ordinary forwards of [beaconId]. While a
  /// removal is still the viewer's current decision a repeat returns it, and
  /// may turn it into `notForMe`. A null [privateNote] keeps the stored one.
  Future<ForwardRemoval> remove({
    required String userId,
    required String beaconId,
    required ContactOutcome reason,
    String? privateNote,
  });

  /// Turns the removal [decisionId] into `notForMe`. Null, with nothing
  /// changed, when it was undone or something newer happened.
  Future<ForwardRemoval?> markNotForMe({
    required String userId,
    required String decisionId,
  });

  /// Puts back what [decisionId] changed; true again when repeated. False,
  /// with nothing changed, when something newer happened.
  Future<bool> undo({required String userId, required String decisionId});

  /// Takes a dismissed Request back to unanswered and withdraws the marks of
  /// its current removal. False when it is no longer dismissed.
  Future<bool> returnToInbox({
    required String userId,
    required String beaconId,
  });
}
