import 'package:injectable/injectable.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/use_case/use_case_base.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_statements_case.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';

import '../entity/statement.dart';
import '../port/statement_repository_port.dart';

/// Statements about the account: its own words and what others published.
typedef StatementsAboutMe = ({
  List<OwnStatement> self,
  List<AttributedStatement> others,
});

/// What the account wrote about another person. The subject is null when their
/// profile cannot be read; the statement stays the author's to manage.
typedef WrittenStatement = ({OwnStatement statement, Profile? subject});

/// Both lists of one read; null for a list that could not be read.
typedef ManagedStatements = ({
  StatementsAboutMe? aboutMe,
  List<WrittenStatement>? written,
});

/// Reads the statements that the signed-in account can edit or take down.
@injectable
final class StatementManagementCase extends UseCaseBase {
  StatementManagementCase(
    this._statements,
    this._profiles,
    this._profileView,
    this._profileStatements, {
    required super.env,
    required super.logger,
  });

  final StatementRepositoryPort _statements;
  final ProfileRepositoryPort _profiles;
  final ProfileViewCase _profileView;
  final ProfileStatementsCase _profileStatements;

  /// What the lists show may have changed, here or on another device.
  Stream<void> changes(String accountId) =>
      _profileStatements.projectionChanges(accountId);

  Future<ManagedStatements> load(String accountId) async {
    final ownRead = _attempt(_statements.ownList());
    final approvedRead = _attempt(_profileStatements.loadApproved());
    final own = await ownRead;
    final approved = await approvedRead;
    if (own == null) return (aboutMe: null, written: null);
    return (
      aboutMe: approved == null
          ? null
          : (
              self: [
                for (final statement in own)
                  if (statement.subjectId == accountId) statement,
              ],
              others: approved,
            ),
      written: await _attempt(
        _withSubjects([
          for (final statement in own)
            if (statement.subjectId != accountId) statement,
        ]),
      ),
    );
  }

  Future<List<WrittenStatement>> _withSubjects(
    List<OwnStatement> statements,
  ) async {
    if (statements.isEmpty) return const [];
    final subjects = {
      for (final subject in await _profiles.fetchProfilesByIds({
        for (final statement in statements) statement.subjectId,
      }))
        subject.id: _profileView.applyContactOverlay(subject),
    };
    return [
      for (final statement in statements)
        (statement: statement, subject: subjects[statement.subjectId]),
    ];
  }

  /// Null when [read] failed: one list that cannot be read leaves the other
  /// usable.
  Future<T?> _attempt<T extends Object>(Future<T> read) async {
    try {
      return await read;
    } on Object catch (error, stackTrace) {
      logger.warning('Statement management read failed', error, stackTrace);
      return null;
    }
  }
}
