/// Keeps Activity in step with the pending statement reviews people may see.
// ignore: one_member_abstracts
abstract interface class StatementReviewDeliveryPort {
  /// Catches up with changes that name no pair, such as a new trust graph, and
  /// with expiry. Repeating it changes nothing.
  Future<void> reconcileAll();
}
