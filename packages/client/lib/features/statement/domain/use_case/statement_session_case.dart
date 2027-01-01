import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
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
    RealtimeSyncCase? realtime,
  }) {
    // A single list for all visible rows and profiles. Switch away from old
    // reads on a write or account change, never replay another user's cards.
    _written = BehaviorSubject<List<OwnStatement>>.seeded(
      const [],
      onListen: () {
        _writtenSub = accountInvalidations
            .startWith('')
            .switchMap(
              (_) =>
                  MergeStream<void>([
                        changes,
                        if (realtime != null) ...[
                          realtime.changesFor(const {
                            RealtimeEntityKind.notification,
                          }),
                          // Publication changes (including removal) can arrive
                          // as profile hints alone. Ignore unrelated profiles.
                          realtime
                              .changesFor(const {
                                RealtimeEntityKind.profile,
                              })
                              .where(
                                (event) => _written.value.any(
                                  (row) => row.subjectId == event.aggregateId,
                                ),
                              ),
                          realtime.catchUps,
                        ],
                      ])
                      .debounceTime(const Duration(milliseconds: 100))
                      .startWith(null)
                      .switchMap(
                        (_) =>
                            Stream.fromFuture(
                              _repository.ownList(),
                            ).handleError((Object error, StackTrace stack) {
                              // A failed refresh says nothing about which cards
                              // remain. Only a successful read or account change
                              // can replace the last list.
                              logger.warning(
                                'Statement cards refresh failed',
                                error,
                                stack,
                              );
                            }),
                      )
                      .startWith(const <OwnStatement>[]),
            )
            .listen(_written.add);
      },
      onCancel: () {
        unawaited(_writtenSub?.cancel());
        _writtenSub = null;
        if (!_written.isClosed) _written.add(const []);
      },
    );
    _accountSub = authCase.currentAccountChanges().listen(_onAccountChanged);
  }

  late final BehaviorSubject<List<OwnStatement>> _written;
  StreamSubscription<List<OwnStatement>>? _writtenSub;
  Stream<List<OwnStatement>> get written => _written.stream;

  static const _uuid = Uuid();

  final StatementRepositoryPort _repository;
  final _changes = StreamController<void>.broadcast();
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

  bool isAccount(String userId) => userId == _accountId;

  /// The new account's ID (empty after signing out), once this state no
  /// longer holds anything of the previous one.
  Stream<String> get accountInvalidations => _invalidations.stream;

  /// Statements by or about this account are no longer what was last read:
  /// it has just changed them, or a refused write has shown that they were
  /// changed elsewhere.
  Stream<void> get changes => _changes.stream;

  @disposeMethod
  Future<void> dispose() async {
    await _accountSub.cancel();
    await _writtenSub?.cancel();
    await _written.close();
    await _changes.close();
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
    await _takeDown(() => _repository.withdraw(statementId: statementId));
    if (accountId != _accountId) return;
    _ownStatements = List.unmodifiable(
      _ownStatements.where((own) => own.statementId != statementId),
    );
    await _reread(refreshOwnStatements);
  }

  /// Takes what another person wrote off this account's profile.
  Future<void> remove({required String revisionId}) =>
      _takeDown(() => _repository.remove(revisionId: revisionId));

  /// Throws [StatementGoneException] when there is nothing left to take down.
  Future<void> _takeDown(Future<void> Function() write) async {
    final accountId = _accountId;
    try {
      await write();
    } on RemoteApiException catch (error, stackTrace) {
      if (error.code != StatementGoneException.code) rethrow;
      _announceChange(accountId);
      Error.throwWithStackTrace(const StatementGoneException(), stackTrace);
    }
    _announceChange(accountId);
  }

  /// A change made as [accountId] says nothing about the next account.
  void _announceChange(String? accountId) {
    if (accountId == _accountId && !_changes.isClosed) _changes.add(null);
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
    OwnStatement? base,
  }) => StatementSubmission(
    submissionKey: _uuid.v4(),
    subjectId: subjectId,
    text: text,
    requestId: requestId,
    base: base,
  );

  /// Sends [submission] once. After a failure the caller may send the same
  /// object again without submitting twice.
  ///
  /// Throws [StatementLinkRefusedException] when the server does not accept
  /// the linked Request, and [StatementRevisionStaleException] when the
  /// revision to replace is no longer current.
  Future<StatementReceipt> submit(StatementSubmission submission) async {
    final accountId = _accountId;
    final base = submission.base;
    try {
      final receipt = await switch ((submission.subjectId, base)) {
        (null, _) => _repository.publish(
          text: submission.text,
          submissionKey: submission.submissionKey,
          statementId: base?.statementId,
          baseRevisionId: base?.revisionId,
          requestId: submission.requestId,
        ),
        (final subjectId?, null) => _repository.submit(
          subjectId: subjectId,
          text: submission.text,
          submissionKey: submission.submissionKey,
          requestId: submission.requestId,
        ),
        (_, final base?) => _repository.edit(
          statementId: base.statementId,
          baseRevisionId: base.revisionId,
          text: submission.text,
          submissionKey: submission.submissionKey,
          requestId: submission.requestId,
        ),
      };
      _announceChange(accountId);
      return receipt;
    } on StatementRevisionStaleException {
      _announceChange(accountId);
      rethrow;
    } on RemoteApiException catch (error, stackTrace) {
      if (error.code == StatementLimitReachedException.code) {
        Error.throwWithStackTrace(
          const StatementLimitReachedException(),
          stackTrace,
        );
      }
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
