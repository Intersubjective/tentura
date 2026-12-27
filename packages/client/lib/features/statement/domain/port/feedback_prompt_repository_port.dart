import 'package:tentura/domain/attention/entity/feedback_prompt.dart';

/// What the account does with its feedback card. A write is never repeated on
/// its own.
abstract interface class FeedbackPromptRepositoryPort {
  /// Whom the card is about now; opening it stores nothing.
  Future<List<FeedbackCollaborator>> collaborators({required String cardId});

  /// Hides the card for three days. Returns the ID by which [undo] takes that
  /// back. The same [actionKey] is always the same choice.
  Future<String> later({required String cardId, required String actionKey});

  /// Ends the prompt for this closure; otherwise like [later].
  Future<String> dismiss({required String cardId, required String actionKey});

  /// False when the choice can no longer be taken back.
  Future<bool> undo({required String cardId, required String actionId});
}
