import '../database/tentura_db.dart';

/// Account-local reads used in the MCP overview and person dossier.
final class AgentPeopleReadRepository {
  const AgentPeopleReadRepository(this._db);

  final TenturaDb _db;

  Future<int> contactChecksToday(String ownerId) async {
    final row = await _db
        .customSelect(
          r'''
SELECT count FROM public.contact_check_usage
WHERE user_id = $1 AND day = public.utc_today()
''',
          variables: [Variable.withString(ownerId)],
        )
        .getSingleOrNull();
    return row?.read<int>('count') ?? 0;
  }

  Future<int> voteToward(String ownerId, String personId) async {
    final row = await _db
        .customSelect(
          r'''
SELECT amount FROM public.vote_user WHERE subject = $1 AND object = $2
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(personId),
          ],
        )
        .getSingleOrNull();
    return row?.read<int>('amount') ?? 0;
  }
}
