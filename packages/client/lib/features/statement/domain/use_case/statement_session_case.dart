import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';

import '../entity/statement.dart';
import '../port/statement_repository_port.dart';
import '../statement_exception.dart';

/// The signed-in account's own statements and the reviews waiting for it.
///
/// Held in memory only and dropped as soon as the account changes. Everything
/// else that shows statements to this account drops them on
/// [accountInvalidations], the one signal for all of them.
@singleton
final class StatementSessionCase extends UseCaseBase {
  StatementSessionCase(
    this._repository,
    AuthCase authCase, {
    required super.env,
    required super.logger,
  }) {
    _accountSub = authCase.currentAccountChanges().listen(_onAccountChanged);
  }

  static const _uuid = Uuid();

  final StatementRepositoryPort _repository;
  final _invalidations = StreamController<String>.broadcast(sync: true);
  late final StreamSubscription<String> _accountSub;

  /// Null until the first account is known.
  String? _accountId;

  List<OwnStatement> _ownStatements = const [];
  List<StatementReview> _reviews = const [];

  /// The latest read of each list; the answer to an older one is ignored.
  int _ownRead = 0;
  int _reviewRead = 0;

  List<OwnStatement> get ownStatements => _ownStatements;

  List<StatementReview> get reviews => _reviews;

  /// The new account's ID (empty after signing out), once this state no
  /// longer holds anything of the previous one.
  Stream<String> get accountInvalidations => _invalidations.stream;

  @disposeMethod
  Future<void> dispose() async {
    await _accountSub.cancel();
    await _invalidations.close();
  }

  void _onAccountChanged(String accountId) {
    final previous = _accountId;
    _accountId = accountId;
    if (previous == null || previous == accountId) return;
    _ownRead++;
    _reviewRead++;
    _ownStatements = const [];
    _reviews = const [];
    _invalidations.add(accountId);
  }

  Future<void> refreshOwnStatements() async {
    final read = ++_ownRead;
    final statements = await _repository.ownList();
    if (read == _ownRead) _ownStatements = List.unmodifiable(statements);
  }

  Future<void> refreshReviews() async {
    final read = ++_reviewRead;
    final reviews = await _repository.reviewList();
    if (read == _reviewRead) _reviews = List.unmodifiable(reviews);
  }

  /// Needs no access to the subject or their profile.
  Future<void> withdraw({required String statementId}) async {
    final accountId = _accountId;
    await _repository.withdraw(statementId: statementId);
    if (accountId != _accountId) return;
    _ownStatements = List.unmodifiable(
      _ownStatements.where((own) => own.statementId != statementId),
    );
    await _reread(refreshOwnStatements);
  }

  /// Throws [StatementRevisionStaleException] when [revisionId] is no longer
  /// current; [reviews] then holds the current wording, undecided.
  Future<void> decide({
    required String revisionId,
    required StatementDecision decision,
    String? note,
  }) async {
    final accountId = _accountId;
    try {
      await _repository.decide(
        revisionId: revisionId,
        decision: decision,
        note: note,
      );
    } on StatementRevisionStaleException {
      await _dropReview(revisionId, accountId);
      rethrow;
    }
    await _dropReview(revisionId, accountId);
  }

  Future<void> _dropReview(String revisionId, String? accountId) async {
    if (accountId != _accountId) return;
    _reviews = List.unmodifiable(
      _reviews.where((review) => review.revisionId != revisionId),
    );
    await _reread(refreshReviews);
  }

  /// The write has already been answered, so a failed re-read must not be
  /// reported as its outcome. The changed row is gone either way.
  Future<void> _reread(Future<void> Function() refresh) async {
    try {
      await refresh();
    } on Object catch (error, stackTrace) {
      logger.warning('Statement re-read failed', error, stackTrace);
    }
  }

  /// Requests that a statement about [subjectId] can link to.
  Future<List<StatementRequest>> sharedRequests({required String subjectId}) =>
      _repository.sharedRequests(subjectId: subjectId);

  StatementSubmission newSubmission({
    required String? subjectId,
    required String text,
    String? requestId,
  }) => StatementSubmission(
    submissionKey: _uuid.v4(),
    subjectId: subjectId,
    text: text,
    requestId: requestId,
  );

  /// Sends [submission] once. After a failure the caller may send the same
  /// object again without submitting twice.
  ///
  /// Throws [StatementLinkRefusedException] when the server does not accept
  /// the linked Request.
  Future<StatementReceipt> submit(StatementSubmission submission) async {
    try {
      return await switch (submission.subjectId) {
        final subjectId? => _repository.submit(
          subjectId: subjectId,
          text: submission.text,
          submissionKey: submission.submissionKey,
          requestId: submission.requestId,
        ),
        null => _repository.publish(
          text: submission.text,
          submissionKey: submission.submissionKey,
          requestId: submission.requestId,
        ),
      };
    } on RemoteApiException catch (error, stackTrace) {
      if (submission.requestId != null &&
          error.code == StatementLinkRefusedException.code) {
        Error.throwWithStackTrace(
          const StatementLinkRefusedException(),
          stackTrace,
        );
      }
      rethrow;
    }
  }
}
