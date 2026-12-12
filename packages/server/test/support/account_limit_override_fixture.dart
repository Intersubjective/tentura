import 'package:postgres/postgres.dart';

/// Inserts into the migrated schema so a missing or incorrect migration fails
/// the same way it would for an operator writing an override.
Future<Result> insertAccountLimitOverride(
  Connection writer,
  String userId, {
  int? phantomActiveCap,
  int? contactCheckDaily,
}) => writer.execute(
  Sql.named('''
INSERT INTO public.account_limit_override
  (user_id, phantom_active_cap, contact_check_daily)
VALUES (@userId, @phantomActiveCap, @contactCheckDaily)
'''),
  parameters: {
    'userId': userId,
    'phantomActiveCap': phantomActiveCap,
    'contactCheckDaily': contactCheckDaily,
  },
);
