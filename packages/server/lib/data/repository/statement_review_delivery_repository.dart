import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/port/statement_review_delivery_port.dart';

import '../database/tentura_db.dart';
import 'attention_dispatch_repository.dart';
import 'feedback_prompt_projection.dart';
import 'person_visibility_repository.dart';
import 'statement_revision_projection.dart';

/// Projects pending statement reviews, return notes and feedback prompts into
/// Activity receipts.
///
/// A review's receipt is created when the author first becomes visible to the
/// subject, withheld while they are not, and deleted once the revision is
/// decided, replaced, withdrawn or expired. The receipt of a return note belongs
/// to the author and follows the same visibility, but lasts as long as the
/// stored note, whatever becomes of the statement. A feedback card is created when
/// there is somebody to write about and withheld while there is nobody, or while
/// its viewer has put it away. Writers call this in their own
/// transaction and readers before they read, so either alone is enough.
@LazySingleton(as: StatementReviewDeliveryPort)
class StatementReviewDeliveryRepository implements StatementReviewDeliveryPort {
  const StatementReviewDeliveryRepository(this._db);

  /// Off until a client can answer, defer or dismiss a feedback card: no other
  /// action clears a pending one, so it would leave its card and dot stuck.
  /// Prompts are still recorded and get their cards once this is on.
  /// tentura-g1sp1.39 turns it on.
  static bool feedbackPromptCardsEnabled = false;

  final TenturaDb _db;

  @override
  Future<void> reconcileAll() => _reconcile(null);

  /// Everything waiting for any of [accountIds].
  Future<void> reconcile(Iterable<String> accountIds) async {
    final ids = accountIds.toSet().toList();
    if (ids.isNotEmpty) await _reconcile(ids);
  }

  Future<void> reconcileStatement(String statementId) async {
    final row = await _db
        .customSelect(
          'SELECT subject_id, author_id FROM public.attributed_statement '
          r'WHERE id = $1 AND subject_id <> author_id',
          variables: [Variable.withString(statementId)],
        )
        .getSingleOrNull();
    if (row == null) return;
    // The author's return notes and feedback progress change as well.
    await reconcile([
      row.read<String>('subject_id'),
      row.read<String>('author_id'),
    ]);
  }

  Future<bool> isShown(String receiptId) async {
    final row = await _db
        .customSelect(
          'SELECT 1 FROM public.notification_outbox '
          r'WHERE id = $1 AND NOT withheld',
          variables: [Variable.withString(receiptId)],
        )
        .getSingleOrNull();
    return row != null;
  }

  Future<void> _reconcile(List<String>? accountIds) async {
    final rows = await _db
        .customSelect(
          '''
WITH waiting AS (
  SELECT '$kStatementReviewPresentationKey' AS presentation_key,
         r.id AS revision_id, s.subject_id AS account_id, s.author_id AS peer_id
  FROM public.attributed_statement s
  JOIN public.statement_revision r ON r.id = s.current_revision_id
  WHERE (\$1::text[] IS NULL OR s.subject_id = ANY(\$1))
    AND s.subject_id <> s.author_id
    AND s.withdrawn_at IS NULL
    AND r.created_at > \$2::timestamptz
    AND NOT EXISTS (
      SELECT 1 FROM public.statement_decision d WHERE d.revision_id = r.id
    )
  UNION ALL
  SELECT '$kStatementResponsePresentationKey',
         response.revision_id, s.author_id, s.subject_id
  FROM public.statement_response response
  JOIN public.attributed_statement s ON s.id = response.statement_id
  WHERE (\$1::text[] IS NULL OR s.author_id = ANY(\$1))
    AND s.subject_id <> s.author_id
), card AS (
  SELECT id, presentation_key, target_entity_id AS revision_id, withheld
  FROM public.notification_outbox
  WHERE (\$1::text[] IS NULL OR account_id = ANY(\$1))
    AND presentation_key IN (
      '$kStatementReviewPresentationKey', '$kStatementResponsePresentationKey'
    )
), wanted AS (
  SELECT card.id AS receipt_id, card.withheld, waiting.presentation_key,
         waiting.revision_id, waiting.account_id,
         CASE WHEN waiting.revision_id IS NULL THEN false ELSE (
           SELECT ${PersonVisibilityRepository.mutualPeer}
           FROM (SELECT waiting.account_id AS ego, waiting.peer_id AS peer,
                        \$3::text AS context) pair
         ) END AS visible
  FROM waiting FULL JOIN card
    ON card.presentation_key = waiting.presentation_key
   AND card.revision_id = waiting.revision_id
)
SELECT receipt_id, presentation_key, revision_id, account_id, visible FROM wanted
WHERE revision_id IS NULL
   OR (receipt_id IS NULL AND visible)
   OR withheld = visible
ORDER BY account_id, revision_id, receipt_id
''',
          variables: [
            Variable(TypedValue(Type.textArray, accountIds)),
            pendingCutoff(),
            Variable.withString(kConstellationContext),
          ],
        )
        .get();
    final prompts = await feedbackCardChanges(_db, accountIds);
    if (rows.isEmpty && prompts.isEmpty) return;

    final ended = <String>[];
    final shown = <String>[];
    final hidden = <String>[];
    final arrived =
        <({String presentationKey, String accountId, String revisionId})>[];
    for (final row in rows) {
      final receiptId = row.readNullable<String>('receipt_id');
      final revisionId = row.readNullable<String>('revision_id');
      if (receiptId == null) {
        arrived.add((
          presentationKey: row.read<String>('presentation_key'),
          accountId: row.read<String>('account_id'),
          revisionId: revisionId!,
        ));
      } else if (revisionId == null) {
        ended.add(receiptId);
      } else {
        (row.read<bool>('visible') ? shown : hidden).add(receiptId);
      }
    }
    final invited = <({String accountId, String promptId})>[];
    for (final row in prompts) {
      final receiptId = row.readNullable<String>('receipt_id');
      final promptId = row.readNullable<String>('prompt_id');
      if (receiptId == null) {
        if (!feedbackPromptCardsEnabled) continue;
        invited.add((
          accountId: row.read<String>('account_id'),
          promptId: promptId!,
        ));
      } else if (promptId == null) {
        ended.add(receiptId);
      } else {
        (row.read<bool>('visible') ? shown : hidden).add(receiptId);
      }
    }
    await _db.withJoinedTransaction(
      () => _withoutActor(() async {
        if (ended.isNotEmpty) {
          await _db.customStatement(
            r'DELETE FROM public.notification_outbox WHERE id = ANY($1)',
            [TypedValue(Type.textArray, ended)],
          );
        }
        await _setWithheld(hidden, true);
        await _setWithheld(shown, false);
        final dispatch = AttentionDispatchRepository(_db);
        for (final item in arrived) {
          if (item.presentationKey == kStatementReviewPresentationKey) {
            await dispatch.recordStatementReview(
              subjectId: item.accountId,
              revisionId: item.revisionId,
            );
          } else {
            await dispatch.recordStatementResponse(
              authorId: item.accountId,
              revisionId: item.revisionId,
            );
          }
        }
        for (final prompt in invited) {
          await dispatch.recordFeedbackPrompt(
            accountId: prompt.accountId,
            promptId: prompt.promptId,
          );
        }
      }),
    );
  }

  Future<void> _setWithheld(List<String> receiptIds, bool withheld) async {
    if (receiptIds.isEmpty) return;
    await _db.customStatement(
      r'UPDATE public.notification_outbox SET withheld = $2 '
      r'WHERE id = ANY($1) AND withheld <> $2',
      [
        TypedValue(Type.textArray, receiptIds),
        TypedValue(Type.boolean, withheld),
      ],
    );
  }

  /// Realtime envelopes name the acting account. Here that can be a person the
  /// recipient has just lost sight of, or the one who sent a private note, so
  /// these writes are nobody's.
  Future<void> _withoutActor(Future<void> Function() write) async {
    final row = await _db
        .customSelect(
          "SELECT COALESCE(current_setting('tentura.mutating_user_id', true), '') AS actor",
        )
        .getSingle();
    await _setActor('');
    await write();
    await _setActor(row.read<String>('actor'));
  }

  Future<void> _setActor(String actorId) => _db.customStatement(
    r"SELECT set_config('tentura.mutating_user_id', $1, true)",
    [actorId],
  );
}
