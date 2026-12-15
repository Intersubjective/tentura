import 'package:tentura_server/consts/constellation_consts.dart';

import '../database/tentura_db.dart';
import 'field_population_sql.dart';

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

  /// Use the same uncapped people population and block filter as Field search.
  Future<bool> isVisible(String ownerId, String personId) async {
    final row = await _db
        .customSelect(
          '''
WITH $fieldPopulationCtesSql
SELECT EXISTS (
  SELECT 1 FROM population p JOIN public."user" u ON u.id = p.id
  WHERE u.id = \$3 AND NOT public.block_hides(\$1, u.id)
) AS visible
''',
          variables: [
            Variable.withString(ownerId),
            Variable.withString(kConstellationContext),
            Variable.withString(personId),
          ],
        )
        .getSingle();
    return row.read<bool>('visible');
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
