import 'package:tentura_server/domain/attention/attention_models.dart';

/// Measured from prompt creation at closure finalization, not card delivery.
const feedbackPromptLifetime = Duration(days: 30);

// The undo window is `undo` in docs/plans/statement-search/policy.json.
const feedbackSnooze = Duration(days: 3);
const feedbackUndoWindow = Duration(seconds: 10);

/// One viewer's invitation to give feedback after one finalized closure.
typedef FeedbackPrompt = ({
  String id,
  String accountId,
  String requestId,

  /// Somebody the viewer may write about has no submission yet.
  bool pending,

  /// Later or Dismiss is in force.
  bool putAway,
});

/// A Later or Dismiss. Only Later has an end.
typedef FeedbackPromptAction = ({
  String id,
  DateTime at,
  DateTime? snoozedUntil,
  bool undone,
});

/// A card is addressed by the ID of its Activity receipt. Null stands for an
/// unknown card, somebody else's card, and an expired card alike.
abstract interface class FeedbackPromptRepositoryPort {
  /// The card as it is listed now, or null when it is not.
  Future<AttentionReceipt?> readCard({
    required String accountId,
    required String cardId,
  });

  /// Makes other actions on the card wait for the current transaction.
  Future<FeedbackPrompt?> lock({
    required String accountId,
    required String cardId,
  });

  Future<bool> isEligible({
    required String promptId,
    required String subjectId,
  });

  Future<FeedbackPromptAction?> findAction(
    FeedbackPrompt prompt, {
    String? id,
    String? key,
  });

  /// Returns the ID of the new action.
  Future<String> putAway(
    FeedbackPrompt prompt, {
    required String key,
    required DateTime at,
    required DateTime? snoozedUntil,
  });

  Future<void> undo(
    FeedbackPrompt prompt, {
    required String actionId,
    required DateTime at,
  });
}
