import 'package:injectable/injectable.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/feedback_prompt.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';

import '../port/feedback_prompt_repository_port.dart';
import '../statement_exception.dart';
import 'statement_activity_case.dart';
import 'statement_session_case.dart';

/// The two ways to put a feedback card away.
enum FeedbackChoice {
  /// For three days, on every device.
  later,

  /// For good.
  dismiss,
}

/// The feedback cards of Activity. Nothing here touches the closure of the
/// Request, its reviews or trust.
@injectable
final class FeedbackPromptCase extends UseCaseBase {
  FeedbackPromptCase(
    this._attention,
    this._prompts,
    this._activity,
    this._session, {
    required super.env,
    required super.logger,
  });

  static const _uuid = Uuid();

  final AttentionCase _attention;
  final FeedbackPromptRepositoryPort _prompts;
  final StatementActivityCase _activity;
  final StatementSessionCase _session;

  Stream<String> get accountInvalidations => _session.accountInvalidations;

  /// The people of a card or what was written about them may have changed.
  Stream<void> get changes =>
      MergeStream<void>([_activity.accessChanges, _session.changes]);

  /// The cards in the loaded part of Activity, starting with the current.
  Stream<Set<String>> get listedCards => _attention
      .watchFeedSession(AttentionFeedDestinationId.activityStream)
      .map(
        (session) => {
          for (final receipt
              in session.pages[session.activeView]?.items ??
                  const <AttentionReceipt>[])
            ?receipt.feedbackPrompt?.cardId,
        },
      );

  /// [prompt] with the people the server names for it now.
  ///
  /// Throws [StatementGoneException] when there is nobody, or no such card.
  Future<FeedbackPrompt> read(FeedbackPrompt prompt) async {
    final collaborators = await orStatementGone(
      _prompts.collaborators(cardId: prompt.cardId),
    );
    if (collaborators.isEmpty) throw const StatementGoneException();
    return prompt.copyWith(collaborators: collaborators);
  }

  /// Names one press of a button; sent again, it is still the same choice.
  String newActionKey() => _uuid.v4();

  /// Returns the ID by which [undo] takes the choice back.
  ///
  /// Throws [StatementGoneException] when the card is no longer there to put
  /// away.
  Future<String> putAway(
    String cardId,
    FeedbackChoice choice, {
    required String actionKey,
  }) => orStatementGone(
    switch (choice) {
      FeedbackChoice.later => _prompts.later(
        cardId: cardId,
        actionKey: actionKey,
      ),
      FeedbackChoice.dismiss => _prompts.dismiss(
        cardId: cardId,
        actionKey: actionKey,
      ),
    },
  );

  /// False when it is too late for that.
  Future<bool> undo({required String cardId, required String actionId}) =>
      _prompts.undo(cardId: cardId, actionId: actionId);

  /// Lets Activity show what has become of a card. That the read failed says
  /// nothing about the write before it.
  Future<void> refreshActivity() async {
    try {
      await _attention.refresh();
    } on Object catch (error, stackTrace) {
      logger.warning('Activity re-read failed', error, stackTrace);
    }
  }
}
