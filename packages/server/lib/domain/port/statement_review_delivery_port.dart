/// Keeps Activity in step with the pending statement reviews and return notes
/// people may see and with the feedback prompts of finalized Requests.
// ignore: one_member_abstracts
abstract interface class StatementReviewDeliveryPort {
  /// Catches up with changes that name no pair, such as a new trust graph, and
  /// with expiry, and shows the prompts of committed closures. Repeating it
  /// changes nothing.
  Future<void> reconcileAll();
}
