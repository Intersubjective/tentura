import 'package:clock/clock.dart';
import 'package:drift_postgres/drift_postgres.dart' show PgTypes;
import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/port/feedback_prompt_repository_port.dart';

import '../database/tentura_db.dart' hide FeedbackPrompt, FeedbackPromptAction;
import 'attention_repository.dart';
import 'feedback_prompt_projection.dart';
import 'statement_review_delivery_repository.dart';
import 'statement_revision_projection.dart';

@LazySingleton(as: FeedbackPromptRepositoryPort)
final class FeedbackPromptRepository implements FeedbackPromptRepositoryPort {
  const FeedbackPromptRepository(this._db);

  final TenturaDb _db;

  @override
  Future<AttentionReceipt?> readCard({
    required String accountId,
    required String cardId,
  }) => AttentionRepository(_db).feedbackCard(
    accountId: accountId,
    receiptId: cardId,
  );

  @override
  Future<FeedbackPrompt?> lock({
    required String accountId,
    required String cardId,
  }) async {
    final locked = await _db
        .customSelect(
          '''
SELECT p.id FROM public.feedback_prompt p
JOIN public.notification_outbox n
  ON n.account_id = p.account_id AND n.target_entity_id = p.id
 AND n.presentation_key = '$kFeedbackPromptPresentationKey'
WHERE n.id = \$1 AND p.account_id = \$2
FOR UPDATE OF p
''',
          variables: [
            Variable.withString(cardId),
            Variable.withString(accountId),
          ],
        )
        .getSingleOrNull();
    if (locked == null) return null;
    // Check lifetime and eligibility after any wait for the previous holder.
    final now = clock.now().toUtc();
    final row = await _db
        .customSelect(
          '''
SELECT p.beacon_id, $feedbackPending AS pending, $feedbackPutAway AS put_away
FROM public.feedback_prompt p
WHERE p.id = \$1 AND $feedbackPromptIsLive
''',
          variables: [
            Variable.withString(locked.read<String>('id')),
            Variable.withString(kConstellationContext),
            feedbackPromptCutoff(now),
            statementTime(now),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return (
      id: locked.read<String>('id'),
      accountId: accountId,
      requestId: row.read<String>('beacon_id'),
      pending: row.read<bool>('pending'),
      putAway: row.read<bool>('put_away'),
    );
  }

  @override
  Future<bool> isEligible({
    required String promptId,
    required String subjectId,
  }) async {
    final row = await _db
        .customSelect(
          '''
SELECT 1 FROM public.feedback_prompt p
WHERE p.id = \$1 AND EXISTS (SELECT 1 $feedbackPeers AND s.subject_id = \$3)
''',
          variables: [
            Variable.withString(promptId),
            Variable.withString(kConstellationContext),
            Variable.withString(subjectId),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }

  @override
  Future<FeedbackPromptAction?> findAction(
    FeedbackPrompt prompt, {
    String? id,
    String? key,
  }) async {
    final row = await _db
        .customSelect(
          r'''
SELECT id, created_at, snoozed_until, undone_at IS NOT NULL AS undone
FROM public.feedback_prompt_action
WHERE prompt_id = $1 AND (id = $2 OR action_key = $3)
''',
          variables: [
            Variable.withString(prompt.id),
            Variable<String>(id),
            Variable<String>(key),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return (
      id: row.read<String>('id'),
      at: row
          .readWithType(PgTypes.timestampWithTimezone, 'created_at')
          .dateTime,
      snoozedUntil: row
          .readNullableWithType(PgTypes.timestampWithTimezone, 'snoozed_until')
          ?.dateTime,
      undone: row.read<bool>('undone'),
    );
  }

  @override
  Future<String> putAway(
    FeedbackPrompt prompt, {
    required String key,
    required DateTime at,
    required DateTime? snoozedUntil,
  }) async {
    final row = await _db
        .customSelect(
          r'''
INSERT INTO public.feedback_prompt_action
  (prompt_id, action_key, created_at, snoozed_until)
VALUES ($1, $2, $3, $4) RETURNING id
''',
          variables: [
            Variable.withString(prompt.id),
            Variable.withString(key),
            statementTime(at),
            Variable(TypedValue(Type.timestampTz, snoozedUntil)),
          ],
        )
        .getSingle();
    await _deliver(prompt);
    return row.read<String>('id');
  }

  @override
  Future<void> undo(
    FeedbackPrompt prompt, {
    required String actionId,
    required DateTime at,
  }) async {
    await _db.customStatement(
      r'UPDATE public.feedback_prompt_action SET undone_at = $2 WHERE id = $1',
      [actionId, TypedValue(Type.timestampTz, at)],
    );
    await _deliver(prompt);
  }

  /// Updates the viewer's Activity with the change that caused it.
  Future<void> _deliver(FeedbackPrompt prompt) =>
      StatementReviewDeliveryRepository(_db).reconcile([prompt.accountId]);
}
