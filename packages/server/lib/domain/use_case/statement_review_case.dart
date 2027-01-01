import 'package:clock/clock.dart';
import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/complaint_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/complaint_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/statement_moderation_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/util/statement_input.dart';

/// Reviews and profiles each apply their live list policy to deep links too.
@lazySingleton
final class StatementReviewCase {
  const StatementReviewCase(
    this._statements,
    this._visibility,
    this._unitOfWork,
    this._moderation,
    this._complaints,
  );

  final StatementRepositoryPort _statements;
  final PersonVisibilityRepositoryPort _visibility;
  final MutatingUnitOfWorkPort _unitOfWork;
  final StatementModerationPort _moderation;
  final ComplaintRepositoryPort _complaints;

  Future<List<VisibleStatementRevision>> listReviews({
    required String subjectId,
  }) async => _visibility.readStatementsForReview(
    viewerId: subjectId,
    context: kConstellationContext,
    candidates: await _statements.currentCandidates(subjectId),
  );

  Future<List<VisibleStatementRevision>> listProfile({
    required String viewerId,
    required String subjectId,
  }) async => _visibility.readProfileStatements(
    viewerId: viewerId,
    context: kConstellationContext,
    candidates: await _statements.currentCandidates(
      checkedStatementId(subjectId),
    ),
  );

  Future<VisibleStatementRevision> readReview({
    required String subjectId,
    required String revisionId,
  }) async => _detail(subjectId, await _revision(revisionId), review: true);

  Future<VisibleStatementRevision> readProfile({
    required String viewerId,
    required String revisionId,
  }) async => _detail(viewerId, await _revision(revisionId), review: false);

  Future<StatementRevisionView> _revision(String revisionId) async =>
      await _statements.readRevision(checkedStatementId(revisionId)) ??
      (throw const IdNotFoundException());

  Future<VisibleStatementRevision> _detail(
    String viewerId,
    StatementRevisionView revision, {
    required bool review,
  }) async {
    final read = review
        ? _visibility.readStatementsForReview
        : _visibility.readProfileStatements;
    final visible = await read(
      viewerId: viewerId,
      context: kConstellationContext,
      candidates: [
        (
          authorId: revision.authorId,
          subjectId: revision.subjectId,
          revisionId: revision.revisionId,
        ),
      ],
    );
    return visible.singleOrNull ?? (throw const IdNotFoundException());
  }

  Future<bool> _visibleToSubject({
    required String authorId,
    required String subjectId,
  }) async {
    final peers = await _visibility.mutuallyVisiblePeerIds(
      viewerId: subjectId,
      peerIds: [authorId],
      context: kConstellationContext,
    );
    return peers.contains(authorId);
  }

  Future<void> decide({
    required String subjectId,
    required String revisionId,
    required StatementOutcome outcome,
    String? note,
  }) => _unitOfWork.run(
    actorUserId: subjectId,
    action: () async {
      final target = await _statements.lockForReview(
        subjectId: subjectId,
        revisionId: checkedStatementId(revisionId),
      );
      final revision = target.current;
      if (!await _visibleToSubject(
        authorId: revision.authorId,
        subjectId: subjectId,
      )) {
        throw const IdNotFoundException();
      }
      if (revision.revisionId != revisionId) {
        throw const StatementRevisionStaleException();
      }
      if (target.removed) throw const IdNotFoundException();
      final text = note == null || note.trim().isEmpty ? null : note;
      if (revision.review case final saved?) {
        final previous = await _statements.readResponse(
          revisionId: revisionId,
          viewerId: revision.authorId,
        );
        if (saved.outcome != outcome || text != previous) {
          throw const IdDuplicateException();
        }
        return;
      }
      if (text != null && text.contains('\u0000')) {
        throw const IdWrongException();
      }
      if (outcome == StatementOutcome.approved) {
        await _statements.validateRequest(
          authorId: revision.authorId,
          subjectId: subjectId,
          requestId: revision.requestId,
        );
      }
      await _statements.decide(
        statementId: revision.statementId,
        revisionId: revisionId,
        decision: outcome.name,
      );
      await _statements.respond(
        statementId: revision.statementId,
        revisionId: revisionId,
        text: text,
      );
    },
  );

  Future<void> remove({
    required String subjectId,
    required String revisionId,
  }) => _unitOfWork.run(
    actorUserId: subjectId,
    action: () async {
      final target = await _statements.lockForReview(
        subjectId: subjectId,
        revisionId: checkedStatementId(revisionId),
        forRemoval: true,
      );
      final revision = target.current;
      if (revision.revisionId != revisionId ||
          revision.review?.outcome != StatementOutcome.approved ||
          !await _visibleToSubject(
            authorId: revision.authorId,
            subjectId: subjectId,
          )) {
        throw const IdNotFoundException();
      }
      if (!target.removed) await _statements.removeApproval(revisionId);
    },
  );

  Future<String?> readResponse({
    required String viewerId,
    required String revisionId,
  }) async {
    final note = (await _response(viewerId, revisionId))?.note;
    return note == '' ? null : note;
  }

  /// Opens a return note from its Activity item or from the reviewed revision.
  /// Any ID that opens nothing for [viewerId] fails like an unknown one.
  Future<StatementResponse> openResponse({
    required String viewerId,
    required String responseId,
  }) async =>
      await _response(viewerId, responseId) ??
      (throw const IdNotFoundException());

  Future<StatementResponse?> _response(
    String viewerId,
    String responseId,
  ) async {
    final response = await _statements.findResponse(
      authorId: viewerId,
      responseId: checkedStatementId(responseId),
    );
    if (response == null ||
        !await _visibleToSubject(
          authorId: response.authorId,
          subjectId: response.subjectId,
        )) {
      return null;
    }
    return response;
  }

  Future<void> reportStatement({
    required String reporterId,
    required String revisionId,
  }) => _unitOfWork.run(
    actorUserId: reporterId,
    action: () async {
      final revision = await _revision(revisionId);
      if (reporterId == revision.authorId) {
        // Own submissions remain readable regardless of the review outcome.
        final current = await _statements.readCurrent(revision.statementId);
        if (current == null ||
            current.revisionId != revisionId ||
            current.withdrawnAt != null) {
          throw const IdNotFoundException();
        }
      } else {
        await _detail(
          reporterId,
          revision,
          review: reporterId == revision.subjectId,
        );
      }
      await _report(reporterId, revisionId, 'statement');
    },
  );

  Future<void> reportResponse({
    required String reporterId,
    required String revisionId,
  }) => _unitOfWork.run(
    actorUserId: reporterId,
    action: () async {
      final response = await openResponse(
        viewerId: reporterId,
        responseId: revisionId,
      );
      if (response.note.isEmpty) throw const IdNotFoundException();
      await _report(reporterId, response.revisionId, 'response');
    },
  );

  Future<void> _report(
    String reporterId,
    String revisionId,
    String kind,
  ) async {
    final copyId = await _moderation.saveCopy(
      revisionId: revisionId,
      kind: kind,
    );
    await _complaints.create(
      ComplaintEntity(
        id: copyId,
        userId: reporterId,
        email: '',
        details: '$kind: $copyId',
        type: ComplaintType.violatesPlatformRules,
        createdAt: clock.now().toUtc(),
      ),
    );
  }
}
