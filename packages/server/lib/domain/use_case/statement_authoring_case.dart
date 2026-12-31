import 'dart:convert';

import 'package:injectable/injectable.dart';

import 'package:tentura_root/consts.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/util/statement_input.dart';

/// What an author does with their own statements. Nothing returned or thrown
/// here depends on whether the subject exists, sees the author, has blocked
/// them. An approval locks that revision against further edits.
@lazySingleton
final class StatementAuthoringCase {
  const StatementAuthoringCase(this._statements, this._unitOfWork);

  /// A user or phantom ID, whether or not it belongs to anyone.
  static final _subjectId = RegExp(r'^(?:U|PH)\w{12}$');

  final StatementRepositoryPort _statements;
  final MutatingUnitOfWorkPort _unitOfWork;

  static bool isValidText(String text) =>
      text.trim().isNotEmpty &&
      !text.contains('\u0000') &&
      text.runes.length <= kDescriptionMaxLength;

  /// Submits a statement about another person for their approval.
  Future<StatementReceipt> submit({
    required String authorId,
    required String subjectId,
    required String text,
    required String submissionKey,
    String? requestId,
  }) async {
    if (subjectId == authorId || !_subjectId.hasMatch(subjectId)) {
      throw const IdWrongException();
    }
    return _create(
      authorId: authorId,
      subjectId: subjectId,
      text: text,
      submissionKey: submissionKey,
      requestId: requestId,
    );
  }

  /// Publishes a self-description, which is the subject's explicit approval.
  /// An edit names the statement and the revision it was based on.
  Future<StatementReceipt> publish({
    required String authorId,
    required String subjectId,
    required String text,
    required String submissionKey,
    String? requestId,
    String? statementId,
    String? baseRevisionId,
  }) async {
    if (subjectId != authorId) throw const IdWrongException();
    return switch ((statementId, baseRevisionId)) {
      (null, null) => _create(
        authorId: authorId,
        subjectId: subjectId,
        text: text,
        submissionKey: submissionKey,
        requestId: requestId,
      ),
      (final statementId?, final baseRevisionId?) => _revise(
        authorId: authorId,
        statementId: statementId,
        baseRevisionId: baseRevisionId,
        text: text,
        submissionKey: submissionKey,
        requestId: requestId,
        aboutSelf: true,
      ),
      _ => throw const IdWrongException(),
    };
  }

  /// Replaces the wording or Request link of a statement about another person.
  /// The new revision needs a new approval.
  Future<StatementReceipt> edit({
    required String authorId,
    required String statementId,
    required String baseRevisionId,
    required String text,
    required String submissionKey,
    String? requestId,
  }) => _revise(
    authorId: authorId,
    statementId: statementId,
    baseRevisionId: baseRevisionId,
    text: text,
    submissionKey: submissionKey,
    requestId: requestId,
    aboutSelf: false,
  );

  /// Needs neither access to the subject nor the current revision. False when
  /// the author has no such statement left to withdraw.
  Future<bool> withdraw({
    required String authorId,
    required String statementId,
  }) => _unitOfWork.run(
    actorUserId: authorId,
    action: () => _statements.withdraw(
      statementId: checkedStatementId(statementId),
      actorId: authorId,
    ),
  );

  Future<List<OwnStatement>> listOwn({required String authorId}) =>
      _statements.listOwn(authorId);

  /// What a statement about [subjectId] may link to. Empty for a stranger and
  /// for an unknown ID alike.
  Future<List<StatementRequest>> listSharedRequests({
    required String authorId,
    required String subjectId,
  }) async => _statements.sharedRequests(
    authorId: authorId,
    subjectId: checkedStatementId(subjectId),
  );

  Future<StatementReceipt> _create({
    required String authorId,
    required String subjectId,
    required String text,
    required String submissionKey,
    required String? requestId,
  }) => _once(
    authorId: authorId,
    text: text,
    submissionKey: submissionKey,
    repeats: (previous) => previous.subjectId == subjectId,
    write: () => _save(
      authorId: authorId,
      subjectId: subjectId,
      submissionKey: submissionKey,
      requestId: requestId,
      write: () => _statements.create(
        authorId: authorId,
        subjectId: subjectId,
        text: text,
        submissionKey: submissionKey,
        requestId: requestId,
      ),
    ),
  );

  Future<StatementReceipt> _revise({
    required String authorId,
    required String statementId,
    required String baseRevisionId,
    required String text,
    required String submissionKey,
    required String? requestId,
    required bool aboutSelf,
  }) => _once(
    authorId: authorId,
    text: text,
    submissionKey: submissionKey,
    repeats: (previous) => previous.statementId == statementId,
    write: () async {
      final current = await _statements.lockForEdit(
        statementId: checkedStatementId(statementId),
        authorId: authorId,
      );
      if (current == null ||
          current.authorId != authorId ||
          current.withdrawnAt != null ||
          (current.subjectId == authorId) != aboutSelf) {
        throw const IdNotFoundException();
      }
      if (current.revisionId != baseRevisionId ||
          (!aboutSelf &&
              current.review?.outcome == StatementOutcome.approved)) {
        throw const StatementRevisionStaleException();
      }
      return _save(
        authorId: authorId,
        subjectId: current.subjectId,
        submissionKey: submissionKey,
        requestId: requestId,
        write: () => _statements.revise(
          authorId: authorId,
          statementId: statementId,
          text: text,
          submissionKey: submissionKey,
          requestId: requestId,
        ),
      );
    },
  );

  /// Commits [write] once per author and key. A retry returns the original
  /// receipt, even if the same command would be rejected by now.
  Future<StatementReceipt> _once({
    required String authorId,
    required String text,
    required String submissionKey,
    required bool Function(StatementReceipt previous) repeats,
    required Future<StatementIds> Function() write,
  }) async {
    if (checkedStatementId(submissionKey).trim().isEmpty) {
      throw const IdWrongException();
    }
    if (!isValidText(text)) {
      throw const IdWrongException(description: 'Invalid statement text');
    }
    return _unitOfWork.run(
      actorUserId: authorId,
      action: () async {
        final previous = await _statements.findSubmission(
          authorId: authorId,
          submissionKey: submissionKey,
        );
        if (previous != null) {
          if (!repeats(previous)) throw const IdWrongException();
          return previous;
        }
        // Retry keys are indexed with the author. Bound new entries in bytes,
        // without breaking retries of longer keys accepted in the past.
        if (utf8.encode(submissionKey).length > 2048) {
          throw const IdWrongException();
        }
        final saved = await write();
        return _statements.readReceipt(saved.revisionId);
      },
    );
  }

  Future<StatementIds> _save({
    required String authorId,
    required String subjectId,
    required String submissionKey,
    required String? requestId,
    required Future<StatementIds> Function() write,
  }) async {
    await _statements.validateRequest(
      authorId: authorId,
      subjectId: subjectId,
      requestId: requestId == null ? null : checkedStatementId(requestId),
    );
    await _statements.reserveSubmission(
      authorId: authorId,
      subjectId: subjectId,
      submissionKey: submissionKey,
    );
    final saved = await write();
    if (subjectId != authorId) return saved;
    // Publishing one's own words is the approval.
    await _statements.decide(
      statementId: saved.statementId,
      revisionId: saved.revisionId,
      decision: StatementOutcome.approved.name,
    );
    return saved;
  }
}
