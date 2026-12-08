import 'package:injectable/injectable.dart';

import '../../domain/port/effective_limits_service.dart';
import '../database/tentura_db.dart';

@LazySingleton(as: EffectiveLimitsService)
final class PostgresEffectiveLimitsService extends EffectiveLimitsService {
  const PostgresEffectiveLimitsService(this._database);

  final TenturaDb _database;

  @override
  Future<({int? activePhantomCap, int? contactCheckDaily})?> readOverride(
    String userId,
  ) async {
    final override = await _database
        .customSelect(
          r'''
SELECT phantom_active_cap, contact_check_daily
FROM public.account_limit_override
WHERE user_id = $1
''',
          variables: [Variable.withString(userId)],
        )
        .getSingleOrNull();
    if (override == null) return null;
    return (
      activePhantomCap: override.readNullable<int>('phantom_active_cap'),
      contactCheckDaily: override.readNullable<int>('contact_check_daily'),
    );
  }
}
