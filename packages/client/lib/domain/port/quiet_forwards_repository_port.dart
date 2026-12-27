import 'package:tentura/domain/entity/quiet_forwards.dart';

/// Whose forwards the signed-in user gets quietly. Private to them: nobody
/// else is told.
abstract class QuietForwardsRepositoryPort {
  /// Fires when the offers, the quiets or the "Quiet automatically" setting may
  /// have changed, here or in another session.
  Stream<void> get changes;

  Future<QuietForwards> fetchQuietForwards();

  /// The quiet it led to; null when the offer is no longer open.
  Future<ActiveQuiet?> acceptOffer({required String offerId});

  /// False when the offer is no longer open.
  Future<bool> declineOffer({required String offerId});

  /// Quiets both Requests and Posts until [showAsUsual]. Returns the id of the
  /// change, for [undoQuietSender]; null when the sender was already quiet by
  /// hand, so there is nothing to undo.
  Future<String?> quietSender({required String senderId});

  /// Brings back what applied before. False when there was nothing to undo.
  Future<bool> undoQuietSender({required String changeId});

  /// Ends every quiet of the sender, whatever its source.
  Future<void> showAsUsual({required String senderId});

  Future<void> dispose();
}
