import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/postgres_advisory_lock_sql.dart';
import 'package:tentura_server/env.dart';

const _usage = '''
Set POSTGRES_DBNAME and the connection settings for the target database.
Usage:
  dart run tool/account_limit_override.dart set --user-id ID [--phantom-active-cap 0..350] [--contact-check-daily COUNT]
  dart run tool/account_limit_override.dart clear --user-id ID
''';

Future<void> main(List<String> args) async {
  final command = _parse(args);
  final target = Platform.environment['POSTGRES_DBNAME']?.trim();
  if (command == null || target == null || target.isEmpty) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final env = Env(
    environment: Environment.test,
    pgDatabase: target,
    printEnv: false,
    isDebugModeOn: false,
  );
  final connection = await Connection.open(
    env.pgEndpoint,
    settings: env.pgEndpointSettings,
  );
  final (:userId, :phantomCap, :dailyLimit) = command;
  try {
    // Order operator changes against create, unmerge and each import chunk.
    await connection.runTx((tx) async {
      await tx.execute(
        Sql(lockAdvisoryScopeSql, types: [Type.text]),
        parameters: [ownerGraphScopeName(userId)],
      );
      if (phantomCap == null && dailyLimit == null) {
        await tx.execute(
          Sql.named(
            'DELETE FROM public.account_limit_override WHERE user_id = @userId',
          ),
          parameters: {'userId': userId},
        );
        return;
      }
      await tx.execute(
        Sql.named('''
INSERT INTO public.account_limit_override AS current_limits
  (user_id, phantom_active_cap, contact_check_daily)
VALUES (@userId, @phantomCap, @dailyLimit)
ON CONFLICT (user_id) DO UPDATE SET
  phantom_active_cap = COALESCE(EXCLUDED.phantom_active_cap, current_limits.phantom_active_cap),
  contact_check_daily = COALESCE(EXCLUDED.contact_check_daily, current_limits.contact_check_daily)
'''),
        parameters: {
          'userId': userId,
          'phantomCap': phantomCap,
          'dailyLimit': dailyLimit,
        },
      );
    });
  } finally {
    await connection.close();
  }
}

({String userId, int? phantomCap, int? dailyLimit})? _parse(List<String> args) {
  if (args case ['clear', '--user-id', final userId] when userId.isNotEmpty) {
    return (userId: userId, phantomCap: null, dailyLimit: null);
  }
  if (args case [
    'set',
    '--user-id',
    final userId,
    ...final options,
  ] when userId.isNotEmpty && options.length.isEven) {
    int? phantomCap;
    int? dailyLimit;
    for (var index = 0; index < options.length; index += 2) {
      final value = int.tryParse(options[index + 1], radix: 10);
      if (value == null || value < 0) return null;
      switch (options[index]) {
        case '--phantom-active-cap' when phantomCap == null && value <= 350:
          phantomCap = value;
        case '--contact-check-daily'
            when dailyLimit == null && value <= 0x7fffffff:
          dailyLimit = value;
        default:
          return null;
      }
    }
    if (phantomCap != null || dailyLimit != null) {
      return (userId: userId, phantomCap: phantomCap, dailyLimit: dailyLimit);
    }
  }
  return null;
}
