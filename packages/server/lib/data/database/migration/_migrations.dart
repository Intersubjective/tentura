import 'dart:math';

import 'package:migrant/migrant.dart';
import 'package:migrant/testing.dart';
import 'package:postgres/postgres.dart';
import 'package:migrant_db_postgresql/migrant_db_postgresql.dart';

part 'm0193.dart';
part 'm0194.dart';
part 'm0195.dart';
part 'm0196.dart';
part 'm0197.dart';
part 'm0198.dart';
part 'm0199.dart';
part 'm0200.dart';
part 'm0201.dart';
part 'm0202.dart';
part 'm0203.dart';
part 'm0204.dart';
part 'm0205.dart';
part 'm0206.dart';
part 'm0207.dart';
part 'm0208.dart';
part 'm0209.dart';
part 'm0210.dart';
part 'm0211.dart';
part 'm0212.dart';
part 'm0213.dart';
part 'm0214.dart';
part 'm0215.dart';
part 'm0216.dart';
part 'm0217.dart';
part 'm0218.dart';
part 'm0219.dart';
part 'm0220.dart';
part 'm0221.dart';
part 'm0222.dart';
part 'm0223.dart';
part 'm0224.dart';
part 'm0225.dart';
part 'm0226.dart';
part 'm0227.dart';
part 'm0228.dart';
part 'm0229.dart';
part 'm0230.dart';
part 'm0231.dart';
part 'm0232.dart';
part 'm0233.dart';
part 'm0234.dart';
part 'm0235.dart';
part 'm0236.dart';
part 'm0237.dart';
part 'm0238.dart';
part 'm0239.dart';
part 'm0240.dart';
part 'm0241.dart';
part 'm0242.dart';
part 'm0243.dart';
part 'm0244.dart';
part 'm0245.dart';
part 'm0246.dart';
part 'm0247.dart';
part 'm0248.dart';
part 'm0249.dart';
part 'm0250.dart';
part 'm0251.dart';
part 'm0252.dart';
part 'm0253.dart';
part 'm0254.dart';
part 'm0255.dart';
part 'm0256.dart';
part 'm0257.dart';
part 'm0258.dart';
part 'm0259.dart';
part 'm0260.dart';
part 'm0261.dart';
part 'm0262.dart';
part 'm0263.dart';
part 'm0264.dart';
part 'm0265.dart';
part 'm0267.dart';
part 'm0268.dart';
part 'm0269.dart';
part 'm0270.dart';
part 'm0271.dart';
part 'm0272.dart';
part 'm0273.dart';
part 'm0274.dart';
part 'm0275.dart';
part 'm0276.dart';
part 'm0277.dart';
part 'm0278.dart';
part 'm0279.dart';
part 'm0280.dart';
part 'm0281.dart';
part 'm0282.dart';
part 'm0283.dart';
part 'm0284.dart';
part 'm0285.dart';
part 'm0286.dart';
part 'm0287.dart';
part 'm0288.dart';
part 'm0289.dart';
part 'm0290.dart';
part 'm0291.dart';
part 'm0292.dart';
part 'm0293.dart';
part 'm0294.dart';
part 'm0295.dart';
part 'm0296.dart';
part 'm0297.dart';
part 'm0298.dart';
part 'm0299.dart';
part 'm0300.dart';
part 'm0301.dart';
part 'm0302.dart';
part 'm0303.dart';
part 'm0304.dart';
part 'm0305.dart';
part 'm0306.dart';
part 'm0307.dart';
part 'm0308.dart';
part 'm0309.dart';
part 'm0310.dart';
part 'm0311.dart';
part 'm0312.dart';
part 'm0313.dart';
part 'm0314.dart';
part 'm0315.dart';
part 'm0316.dart';
part 'm0317.dart';
part 'm0318.dart';
part 'm0319.dart';
part 'm0320.dart';
part 'm0321.dart';
part 'm0322.dart';
part 'm0323.dart';
part 'm0324.dart';
part 'm0325.dart';
part 'm0326.dart';
part 'm0327.dart';
part 'm0328.dart';
part 'm0329.dart';
part 'm0330.dart';
part 'm0331.dart';
part 'm0332.dart';
part 'm0333.dart';
part 'm0334.dart';
part 'm0335.dart';
part 'm0336.dart';
part 'm0337.dart';
part 'm0338.dart';
part 'm0339.dart';
part 'm0340.dart';
part 'm0341.dart';
part 'm0342.dart';
part 'm0343.dart';
part 'm0344.dart';
part 'm0345.dart';
part 'm0346.dart';
part 'm0347.dart';
part 'm0348.dart';
part 'm0349.dart';
part 'm0350.dart';
part 'm0351.dart';
part 'm0352.dart';
part 'm0353.dart';
part 'm0354.dart';
part 'm0355.dart';
part 'm0356.dart';
part 'm0357.dart';
part 'm0358.dart';
part 'm0359.dart';
part 'm0360.dart';
part 'm0361.dart';
part 'm0362.dart';
part 'm0363.dart';
part 'm0364.dart';
part 'm0365.dart';
part 'm0366.dart';
part 'm0367.dart';
part 'm0368.dart';
part 'm0369.dart';
part 'm0370.dart';
part 'm0371.dart';
part 'm0372.dart';
part 'm0373.dart';
part 'm0374.dart';
part 'm0375.dart';
part 'm0376.dart';
part 'm0377.dart';
part 'm0378.dart';
part 'm0379.dart';
part 'm0380.dart';
part 'm0381.dart';
part 'm0382.dart';
part 'm0383.dart';
part 'm0384.dart';
part 'm0385.dart';
part 'm0386.dart';
part 'm0387.dart';
part 'm0388.dart';
part 'm0389.dart';
part 'm0390.dart';
part 'm0391.dart';
part 'm0392.dart';
part 'm0393.dart';
part 'm0394.dart';
part 'm0395.dart';
part 'm0396.dart';
part 'm0397.dart';
part 'm0398.dart';
part 'm0399.dart';
part 'm0400.dart';
part 'm0401.dart';
part 'm0402.dart';
part 'm0403.dart';
part 'm0404.dart';
part 'm0405.dart';
part 'm0406.dart';
part 'm0407.dart';
part 'm0408.dart';
part 'm0409.dart';
part 'm0410.dart';
part 'm0411.dart';
part 'm0412.dart';
part 'm0413.dart';
part 'm0414.dart';
part 'm0415.dart';
part 'm0416.dart';
part 'm0417.dart';
part 'm0418.dart';
part 'm0419.dart';
part 'm0420.dart';
part 'm0421.dart';
part 'm0422.dart';
part 'm0423.dart';
part 'm0424.dart';
part 'm0425.dart';
part 'm0426.dart';
part 'm0427.dart';
part 'm0428.dart';
part 'm0429.dart';
part 'm0430.dart';
part 'm0431.dart';
part 'm0432.dart';
part 'm0433.dart';
part 'm0434.dart';
part 'm0435.dart';
part 'm0436.dart';
part 'm0437.dart';
part 'm0438.dart';
part 'm0439.dart';
part 'm0440.dart';
part 'm0441.dart';
part 'm0442.dart';
part 'm0443.dart';
part 'm0444.dart';
part 'm0445.dart';
part 'm0446.dart';
part 'm0447.dart';
part 'm0455.dart';
part 'm0456.dart';
part 'm0457.dart';
part 'm0458.dart';

/// `m0193` is a squashed baseline, not an ordinary migration: it is a generated
/// `pg_dump` of the schema that `m0001`…`m0192` (plus the out-of-band `0161a`
/// and `0163a`) used to build, verified character-identical to it. Regenerate
/// it with `tool/squash_baseline.dart`; never hand-edit it.
///
/// migrant applies `getInitial` only to a database with no `schema_version`
/// rows, and otherwise takes the first version sorting after
/// `MAX(schema_version.version)`. So a database at or past `0193` skips the
/// baseline entirely — but one *below* it would be handed the baseline and
/// would create objects over live ones. Check `MAX(version)` before deploying a
/// squash; see `docs/plans/migration-squash-plan.md`.
///
/// New migrations append here in increasing version order. That order is
/// load-bearing and `migration_registry_test.dart` guards it.
///
/// **Never edit a migration that has shipped, and never reuse a version
/// number.** migrant records a version once and never revisits it, so an
/// in-place edit reaches only the databases that had not yet reached that
/// version — the others keep the old schema silently and forever. Every drift
/// item found in the 2026-09-20 audit came from exactly this: `m0007` gained a
/// statement after it shipped, `m0133` gained a `DROP`, and version `0123` was
/// repurposed for an unrelated migration. See
/// `docs/plans/migration-squash-plan.md` §10. Correct a shipped migration by
/// adding a new one that asserts the intended state, the way `m0194` does.
final _allMigrations = <Migration>[
  m0193,
  m0194,
  m0195,
  m0196,
  m0197,
  m0198,
  m0199,
  m0200,
  m0201,
  m0202,
  m0203,
  m0204,
  m0205,
  m0206,
  m0207,
  m0208,
  m0209,
  m0210,
  m0211,
  m0212,
  m0213,
  m0214,
  m0215,
  m0216,
  m0217,
  m0218,
  m0219,
  m0220,
  m0221,
  m0222,
  m0223,
  m0224,
  m0225,
  m0226,
  m0227,
  m0228,
  m0229,
  m0230,
  m0231,
  m0232,
  m0233,
  m0234,
  m0235,
  m0236,
  m0237,
  m0238,
  m0239,
  m0240,
  m0241,
  m0242,
  m0243,
  m0244,
  m0245,
  m0246,
  m0247,
  m0248,
  m0249,
  m0250,
  m0251,
  m0252,
  m0253,
  m0254,
  m0255,
  m0256,
  m0257,
  m0258,
  m0259,
  m0260,
  m0261,
  m0262,
  m0263,
  m0264,
  m0265,
  m0267,
  m0268,
  m0269,
  m0270,
  m0271,
  m0272,
  m0273,
  m0274,
  m0275,
  m0276,
  m0277,
  m0278,
  m0279,
  m0280,
  m0281,
  m0282,
  m0283,
  m0284,
  m0285,
  m0286,
  m0287,
  m0288,
  m0289,
  m0290,
  m0291,
  m0292,
  m0293,
  m0294,
  m0295,
  m0296,
  m0297,
  m0298,
  m0299,
  m0300,
  m0301,
  m0302,
  m0303,
  m0304,
  m0305,
  m0306,
  m0307,
  m0308,
  m0309,
  m0310,
  m0311,
  m0312,
  m0313,
  m0314,
  m0315,
  m0316,
  m0317,
  m0318,
  m0319,
  m0320,
  m0321,
  m0322,
  m0323,
  m0324,
  m0325,
  m0326,
  m0327,
  m0328,
  m0329,
  m0330,
  m0331,
  m0332,
  m0333,
  m0334,
  m0335,
  m0336,
  m0337,
  m0338,
  m0339,
  m0340,
  m0341,
  m0342,
  m0343,
  m0344,
  m0345,
  m0346,
  m0347,
  m0348,
  m0349,
  m0350,
  m0351,
  m0352,
  m0353,
  m0354,
  m0355,
  m0356,
  m0357,
  m0358,
  m0359,
  m0360,
  m0361,
  m0362,
  m0363,
  m0364,
  m0365,
  m0366,
  m0367,
  m0368,
  m0369,
  m0370,
  m0371,
  m0372,
  m0373,
  m0374,
  m0375,
  m0376,
  m0377,
  m0378,
  m0379,
  m0380,
  m0381,
  m0382,
  m0383,
  m0384,
  m0385,
  m0386,
  m0387,
  m0388,
  m0389,
  m0390,
  m0391,
  m0392,
  m0393,
  m0394,
  m0395,
  m0396,
  m0397,
  m0398,
  m0399,
  m0400,
  m0401,
  m0402,
  m0403,
  m0404,
  m0405,
  m0406,
  m0407,
  m0408,
  m0409,
  m0410,
  m0411,
  m0412,
  m0413,
  m0414,
  m0415,
  m0416,
  m0417,
  m0418,
  m0419,
  m0420,
  m0421,
  m0422,
  m0423,
  m0424,
  m0425,
  m0426,
  m0427,
  m0428,
  m0429,
  m0430,
  m0431,
  m0432,
  m0433,
  m0434,
  m0435,
  m0436,
  m0437,
  m0438,
  m0439,
  m0440,
  m0441,
  m0442,
  m0443,
  m0444,
  m0445,
  m0446,
  m0447,
  m0455,
  m0456,
  m0457,
  m0458,
];

/// Test inventory in the exact order passed to migrant.
List<Migration> get migrationsForTesting => List.unmodifiable(_allMigrations);

// m0289 used the live unread helper before m0300 froze the identical body.
// Keep the original interpolation byte-for-byte using that shipped snapshot.
String requestUnreadMessageCountBodySql({
  required String viewer,
  required String beaconId,
}) {
  final signature =
      'request_unread_message_count($viewer text, $beaconId text)';
  final statement = m0300.statements.singleWhere(
    (sql) => sql.startsWith('CREATE OR REPLACE FUNCTION public.$signature'),
  );
  const bodyStart = 'AS \$\$\nSELECT ';
  return statement.substring(
    statement.indexOf(bodyStart) + bodyStart.length,
    statement.lastIndexOf('\n\$\$'),
  );
}

const _schemaUpgradeLockKey = 'tentura_schema_upgrade';
final _upgradeBackoff = Random();

/// Migrant's gateway uses `LOCK TABLE … NOWAIT` and a try-advisory lock, so
/// parallel disposable-database upgrades throw [RaceCondition]. Serialize
/// with a blocking lock and retry the leftover races.
Future<void> _upgradeLocked(
  Connection connection,
  List<Migration> migrations,
) async {
  await connection.execute(
    Sql.named('SELECT pg_advisory_lock(hashtext(@key))'),
    parameters: {'key': _schemaUpgradeLockKey},
  );
  try {
    RaceCondition? last;
    for (var attempt = 0; attempt < 40; attempt++) {
      try {
        await Database(
          PostgreSQLGateway(connection),
        ).upgrade(InMemory(migrations));
        return;
      } on RaceCondition catch (error) {
        last = error;
        await Future<void>.delayed(
          Duration(
            milliseconds: 40 + attempt * 25 + _upgradeBackoff.nextInt(40),
          ),
        );
      }
    }
    throw StateError(
      'schema upgrade raced after retries (${last?.message})',
    );
  } finally {
    await connection.execute(
      Sql.named('SELECT pg_advisory_unlock(hashtext(@key))'),
      parameters: {'key': _schemaUpgradeLockKey},
    );
  }
}

Future<void> migrateDbSchema(Connection connection) =>
    _upgradeLocked(connection, _allMigrations);

/// Applies an explicit migration list (truncated/legacy registries in tests).
Future<void> migrateDbSchemaFrom(
  Connection connection,
  List<Migration> migrations,
) => _upgradeLocked(connection, migrations);

/// Test helper: apply migrations through [lastInclusiveVersion] only.
Future<void> migrateDbSchemaThrough(
  Connection connection,
  String lastInclusiveVersion,
) {
  final selected = <Migration>[];
  for (final migration in _allMigrations) {
    selected.add(migration);
    if (migration.version == lastInclusiveVersion) {
      break;
    }
  }
  if (selected.isEmpty || selected.last.version != lastInclusiveVersion) {
    throw ArgumentError.value(
      lastInclusiveVersion,
      'lastInclusiveVersion',
      'unknown migration version',
    );
  }
  return _upgradeLocked(connection, selected);
}
