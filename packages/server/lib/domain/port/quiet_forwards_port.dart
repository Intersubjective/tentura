import '../entity/quiet_forwards.dart';

/// The viewer's quiet forwards. When a question or an automatic quiet comes
/// about is decided in the database, together with the contact that led to it
/// (m0431); here the viewer reads and answers. Every change is one
/// transaction, and may be repeated.
abstract interface class QuietForwardsPort {
  Future<QuietForwards> of(String viewerId);

  /// The quiet [offerId] led to, also when it was accepted before. Null, with
  /// nothing changed, when it is not [viewerId]'s question or no longer open.
  Future<ActiveQuiet?> acceptOffer({
    required String viewerId,
    required String offerId,
  });

  /// Never asks about the sender again. False, with nothing changed, when it
  /// is not [viewerId]'s question or no longer open.
  Future<bool> declineOffer({
    required String viewerId,
    required String offerId,
  });

  /// Returns the id of the change, for [undoQuietSender]. Null, with nothing
  /// changed, when the sender is already quiet by hand: undoing this call must
  /// not end that earlier quiet.
  Future<String?> quietSender({
    required String viewerId,
    required String senderId,
  });

  /// Brings back what the manual quiet covered. False when it is over.
  Future<bool> undoQuietSender({
    required String viewerId,
    required String changeId,
  });

  /// Ends every quiet of [senderId]; what they were for starts from zero.
  Future<void> showAsUsual({
    required String viewerId,
    required String senderId,
  });

  /// Ends quiets whose time is over, for at most [limit] viewers, and returns
  /// for how many.
  Future<int> expireDue({required int limit});
}
