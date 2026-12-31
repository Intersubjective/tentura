import 'package:injectable/injectable.dart';
import 'package:rxdart/rxdart.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/features/statement/domain/port/statement_repository_port.dart';
import 'package:tentura/features/statement/domain/statement_exception.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';

import 'profile_view_case.dart';

typedef AttributedStatement = ({ProfileStatement statement, Profile author});

/// Published statements about one person, each with who wrote it.
@injectable
final class ProfileStatementsCase {
  ProfileStatementsCase(
    this._statements,
    this._profiles,
    this._profileView,
    this._session,
  );

  final StatementRepositoryPort _statements;
  final ProfileRepositoryPort _profiles;
  final ProfileViewCase _profileView;
  final StatementSessionCase _session;

  /// Whatever changes the profile can change who may see its statements.
  Stream<void> projectionChanges(String subjectId) => MergeStream<void>([
    _profileView.projectionChanges(subjectId),
    _session.changes,
  ]);

  Stream<List<OwnStatement>> writtenAbout(String subjectId) =>
      _session.written.map(
        (rows) => [
          for (final row in rows)
            if (row.subjectId == subjectId &&
                row.status == OwnStatementStatus.submitted)
              row,
        ],
      );

  Stream<String> get accountInvalidations => _session.accountInvalidations;

  /// One statement as [load] for [subjectId] would list it now.
  Future<ProfileStatement> detail(
    String revisionId, {
    required String subjectId,
  }) async {
    if (!_session.isAccount(subjectId)) {
      return _statements.profileDetail(revisionId: revisionId);
    }
    return (await _aboutAccount()).firstWhere(
      (statement) => statement.revisionId == revisionId,
      orElse: () => throw const StatementGoneException(),
    );
  }

  Future<void> report(String revisionId) =>
      _statements.report(revisionId: revisionId);

  Future<List<AttributedStatement>> load(String subjectId) async {
    // The own profile before the account is known.
    if (subjectId.isEmpty) return const [];
    return _attribute(
      _session.isAccount(subjectId)
          ? await _aboutAccount()
          : await _statements.profileList(subjectId: subjectId),
    );
  }

  /// What others wrote about the signed-in account and it approved.
  Future<List<AttributedStatement>> loadApproved() async =>
      _attribute(await _approved());

  /// The account has separate lists for its own words and approved reviews.
  Future<List<ProfileStatement>> _aboutAccount() async {
    final (own, approved) = await (_statements.ownList(), _approved()).wait;
    return [
      for (final statement in own)
        if (_session.isAccount(statement.subjectId))
          ProfileStatement(
            statementId: statement.statementId,
            revisionId: statement.revisionId,
            authorId: statement.subjectId,
            subjectId: statement.subjectId,
            text: statement.text,
            request: statement.request,
          ),
      ...approved,
    ];
  }

  Future<List<ProfileStatement>> _approved() async => [
    for (final review in await _statements.reviewList())
      if (review.decision == StatementDecision.approved)
        ProfileStatement(
          statementId: review.statementId,
          revisionId: review.revisionId,
          authorId: review.authorId,
          subjectId: review.subjectId,
          text: review.text,
          request: review.request,
        ),
  ];

  Future<List<AttributedStatement>> _attribute(
    List<ProfileStatement> statements,
  ) async {
    if (statements.isEmpty) return const [];
    final authors = {
      for (final author in await _profiles.fetchProfilesByIds({
        for (final statement in statements) statement.authorId,
      }))
        author.id: _profileView.applyContactOverlay(author),
    };
    return [
      for (final statement in statements)
        // An author who went out of sight between the two reads takes the
        // statement along: it is never shown without its author.
        if (authors[statement.authorId] case final author?)
          (statement: statement, author: author),
    ];
  }
}
