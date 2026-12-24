import 'package:clock/clock.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/feedback_prompt_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import 'statement_authoring_case.dart';

/// What a participant does with their feedback card after a Request was
/// finalized. Nothing here touches the closure, its evaluation or trust. An
/// unknown card, somebody else's and one that no longer applies are all
/// "not found".
@lazySingleton
final class FeedbackPromptCase {
  const FeedbackPromptCase(
    this._prompts,
    this._statements,
    this._authoring,
    this._unitOfWork,
  );

  final FeedbackPromptRepositoryPort _prompts;
  final StatementRepositoryPort _statements;
  final StatementAuthoringCase _authoring;
  final MutatingUnitOfWorkPort _unitOfWork;

  /// The card with its current collaborators, for the picker. Closing the
  /// picker needs no call: opening it stores nothing.
  Future<AttentionReceipt> open({
    required String accountId,
    required String cardId,
  }) async =>
      await _prompts.readCard(accountId: accountId, cardId: cardId) ??
      (throw const IdNotFoundException());

  /// Hides the card for three days. Returns the handle for [undo].
  Future<String> later({
    required String accountId,
    required String cardId,
    required String actionKey,
  }) => _putAway(accountId, cardId, actionKey, snooze: feedbackSnooze);

  /// Ends the prompt for this closure. Returns the handle for [undo].
  Future<String> dismiss({
    required String accountId,
    required String cardId,
    required String actionKey,
  }) => _putAway(accountId, cardId, actionKey, snooze: null);

  Future<String> _putAway(
    String accountId,
    String cardId,
    String actionKey, {
    required Duration? snooze,
  }) async {
    if (actionKey.trim().isEmpty) throw const IdWrongException();
    return _withCard(accountId, cardId, (prompt) async {
      final previous = await _prompts.findAction(prompt, key: actionKey);
      if (previous != null) {
        if ((previous.snoozedUntil == null) != (snooze == null)) {
          throw const IdWrongException();
        }
        return previous.id;
      }
      // Another device was first. Its choice stands until it is undone, so
      // there is never more than one action in force.
      if (prompt.putAway) throw const IdNotFoundException();
      final now = clock.now().toUtc();
      return _prompts.putAway(
        prompt,
        key: actionKey,
        at: now,
        snoozedUntil: snooze == null ? null : now.add(snooze),
      );
    });
  }

  /// Takes back [actionId] while the window is open. False when it is too late
  /// or another choice has been made since. An action that this card never had
  /// is "not found", whoever it belongs to.
  Future<bool> undo({
    required String accountId,
    required String cardId,
    required String actionId,
  }) => _withCard(accountId, cardId, (prompt) async {
    final action =
        await _prompts.findAction(prompt, id: actionId) ??
        (throw const IdNotFoundException());
    final now = clock.now().toUtc();
    if (now.isAfter(action.at.add(feedbackUndoWindow))) return false;
    if (action.undone) return !prompt.putAway;
    await _prompts.undo(prompt, actionId: action.id, at: now);
    return true;
  });

  /// Submits a statement linked to the card's Request, if [subjectId] is still
  /// someone the card may offer.
  Future<StatementReceipt> submit({
    required String accountId,
    required String cardId,
    required String subjectId,
    required String text,
    required String submissionKey,
  }) => _unitOfWork.run(
    actorUserId: accountId,
    action: () async {
      final prompt = await _prompts.lock(accountId: accountId, cardId: cardId);
      if (prompt == null) throw const IdNotFoundException();
      // A retry gets its receipt even if the card has changed since.
      final previous = await _statements.findSubmission(
        authorId: accountId,
        submissionKey: submissionKey,
      );
      if (previous == null &&
          !await _prompts.isEligible(
            promptId: prompt.id,
            subjectId: subjectId,
          )) {
        throw const IdNotFoundException();
      }
      return _authoring.submit(
        authorId: accountId,
        subjectId: subjectId,
        text: text,
        submissionKey: submissionKey,
        requestId: prompt.requestId,
      );
    },
  );

  Future<T> _withCard<T>(
    String accountId,
    String cardId,
    Future<T> Function(FeedbackPrompt prompt) action,
  ) => _unitOfWork.run(
    actorUserId: accountId,
    action: () async {
      final prompt = await _prompts.lock(accountId: accountId, cardId: cardId);
      if (prompt == null || !prompt.pending) throw const IdNotFoundException();
      return action(prompt);
    },
  );
}
