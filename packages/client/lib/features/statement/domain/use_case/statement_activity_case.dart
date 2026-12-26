import 'package:collection/collection.dart';
import 'package:injectable/injectable.dart';
import 'package:rxdart/rxdart.dart';

import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';

import '../entity/statement.dart';
import '../port/statement_repository_port.dart';
import '../statement_exception.dart';
import 'statement_session_case.dart';

/// What the Activity card of a notice says. The person is null when their
/// profile cannot be read. The wording is null for a response: neither its
/// note nor its decision leaves the opened surface.
typedef StatementNoticeCard = ({Profile? person, String? wording});

typedef _NoticeContent = ({
  StatementNotice notice,
  String personId,
  String? wording,
});

/// The content of one notice, as the server gave it when it was opened.
sealed class OpenedStatement {
  const OpenedStatement({required this.notice, required this.person});

  final StatementNotice notice;

  /// The author of the reviewed words, or the subject who answered; null when
  /// their profile cannot be read.
  final Profile? person;
}

final class OpenedStatementReview extends OpenedStatement {
  const OpenedStatementReview({
    required super.notice,
    required super.person,
    required this.review,
  });

  final StatementReview review;
}

final class OpenedStatementResponse extends OpenedStatement {
  const OpenedStatementResponse({
    required super.notice,
    required super.person,
    required this.response,
  });

  final StatementResponse response;
}

/// Reviews and responses that Activity points the signed-in account to.
@injectable
final class StatementActivityCase extends UseCaseBase {
  StatementActivityCase(
    this._attention,
    this._statements,
    this._session,
    this._profiles,
    this._profileView,
    this._realtime, {
    required super.env,
    required super.logger,
  });

  final AttentionCase _attention;
  final StatementRepositoryPort _statements;
  final StatementSessionCase _session;
  final ProfileRepositoryPort _profiles;
  final ProfileViewCase _profileView;
  final RealtimeSyncCase _realtime;

  /// The notices in the loaded part of Activity, starting with the current.
  Stream<Set<StatementNotice>> get notices => _attention
      .watchFeedSession(AttentionFeedDestinationId.activityStream)
      .map(
        (session) => {
          for (final receipt
              in session.pages[session.activeView]?.items ??
                  const <AttentionReceipt>[])
            ?receipt.statementNotice,
        },
      )
      .distinct(const SetEquality<StatementNotice>().equals);

  /// The server may now answer differently about any notice.
  Stream<void> get accessChanges => MergeStream<void>([
    _realtime.changesFor(const {RealtimeEntityKind.notification}),
    _realtime.catchUps,
    _realtime.blockMarkers,
  ]);

  Stream<String> get accountInvalidations => _session.accountInvalidations;

  /// The cards of [notices]; one that the server no longer gives has none.
  ///
  /// A notice that could not be read keeps its card from [previous].
  Future<Map<StatementNotice, StatementNoticeCard>> cards(
    Set<StatementNotice> notices, {
    required Map<StatementNotice, StatementNoticeCard> previous,
  }) async {
    final unread = <StatementNotice>{};
    Future<Iterable<_NoticeContent>> attempt(
      Set<StatementNotice> about,
      Future<Iterable<_NoticeContent>> Function() read,
    ) async {
      try {
        return about.isEmpty ? const [] : await read();
      } on StatementGoneException {
        return const [];
      } on Object catch (error, stackTrace) {
        logger.warning('Statement card read failed', error, stackTrace);
        unread.addAll(about);
        return const [];
      }
    }

    final reviews = {
      for (final notice in notices)
        if (notice.kind == StatementNoticeKind.review) notice,
    };
    final contents = (await Future.wait([
      attempt(reviews, () => _reviewContents(reviews)),
      for (final notice in notices.difference(reviews))
        attempt({notice}, () async {
          final response = await _response(notice);
          return [
            (notice: notice, personId: response.subjectId, wording: null),
          ];
        }),
    ])).expand((read) => read).toList();
    final people = await _people({
      for (final content in contents) content.personId,
    });
    return {
      for (final (:notice, :personId, :wording) in contents)
        notice: (person: people[personId], wording: wording),
      for (final notice in unread) notice: ?previous[notice],
    };
  }

  /// Reads [notice] from the server, whatever its card says.
  ///
  /// Throws [StatementGoneException] when the server does not give it to this
  /// account, for whatever reason, or when it is a review already decided.
  Future<OpenedStatement> open(StatementNotice notice) async {
    switch (notice.kind) {
      case StatementNoticeKind.review:
        final review = await _orGone(
          _statements.reviewDetail(revisionId: notice.revisionId),
        );
        if (review.decision != null) throw const StatementGoneException();
        return OpenedStatementReview(
          notice: notice,
          person: (await _people({review.authorId}))[review.authorId],
          review: review,
        );
      case StatementNoticeKind.response:
        final response = await _response(notice);
        return OpenedStatementResponse(
          notice: notice,
          person: (await _people({response.subjectId}))[response.subjectId],
          response: response,
        );
    }
  }

  /// Reports the reviewed statement, or the note of a response.
  Future<void> report(OpenedStatement opened) => switch (opened) {
    OpenedStatementReview(:final review) => _statements.report(
      revisionId: review.revisionId,
    ),
    OpenedStatementResponse(:final response) => _statements.responseReport(
      revisionId: response.revisionId,
    ),
  };

  /// Sends [decision] about the wording in [opened], once.
  ///
  /// Returns null when it was saved. When the author has changed the statement
  /// nothing was, and the current wording is returned for a new decision.
  /// Throws [StatementGoneException] when there is nothing left to decide.
  Future<OpenedStatementReview?> decide(
    OpenedStatementReview opened, {
    required StatementDecision decision,
    required String? note,
  }) async {
    final OpenedStatementReview(:person, :review) = opened;
    try {
      await _orGone(
        _session.decide(
          revisionId: review.revisionId,
          decision: decision,
          note: note,
        ),
      );
      return null;
    } on StatementRevisionStaleException {
      final current = _session.reviews.firstWhereOrNull(
        (other) =>
            other.statementId == review.statementId && other.decision == null,
      );
      if (current == null) throw const StatementGoneException();
      return OpenedStatementReview(
        notice: (
          kind: StatementNoticeKind.review,
          revisionId: current.revisionId,
        ),
        person: person,
        review: current,
      );
    }
  }

  /// The undecided ones among [notices].
  Future<Iterable<_NoticeContent>> _reviewContents(
    Set<StatementNotice> notices,
  ) async {
    await _session.refreshReviews();
    return [
      for (final review in _session.reviews)
        if (review.decision == null)
          if ((
                kind: StatementNoticeKind.review,
                revisionId: review.revisionId,
              )
              case final notice when notices.contains(notice))
            (notice: notice, personId: review.authorId, wording: review.text),
    ];
  }

  Future<StatementResponse> _response(StatementNotice notice) =>
      _orGone(_statements.responseDetail(responseId: notice.revisionId));

  Future<T> _orGone<T>(Future<T> read) async {
    try {
      return await read;
    } on RemoteApiException catch (error, stackTrace) {
      if (error.code != StatementGoneException.code) rethrow;
      Error.throwWithStackTrace(const StatementGoneException(), stackTrace);
    }
  }

  Future<Map<String, Profile>> _people(Set<String> ids) async => {
    if (ids.isNotEmpty)
      for (final person in await _profiles.fetchProfilesByIds(ids))
        person.id: _profileView.applyContactOverlay(person),
  };
}
