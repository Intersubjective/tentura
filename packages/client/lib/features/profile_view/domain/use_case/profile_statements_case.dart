import 'package:injectable/injectable.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/features/statement/domain/port/statement_repository_port.dart';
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
  Stream<void> projectionChanges(String subjectId) =>
      _profileView.projectionChanges(subjectId);

  Stream<String> get accountInvalidations => _session.accountInvalidations;

  Future<ProfileStatement> detail(String revisionId) =>
      _statements.profileDetail(revisionId: revisionId);

  Future<void> report(String revisionId) =>
      _statements.report(revisionId: revisionId);

  Future<List<AttributedStatement>> load(String subjectId) async {
    // The own profile before the account is known.
    if (subjectId.isEmpty) return const [];
    final statements = await _statements.profileList(subjectId: subjectId);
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
