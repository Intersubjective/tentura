import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

/// Check both the database ACL and actual access. Hasura connects as owner,
/// so untracked metadata is a separate requirement. Tag callers `repo-files`.
Future<void> expectNoDirectGrants(Connection db, List<String> tables) async {
  expect(tables, isNotEmpty);
  final document =
      jsonDecode(File('../../hasura/metadata.json').readAsStringSync())
          as Map<String, Object?>;
  final metadata = document['metadata']! as Map<String, Object?>;
  final sources = metadata['sources']! as List<Object?>;
  expect(sources, isNotEmpty);
  final tracked = <String>{};
  for (final source in sources.cast<Map<String, Object?>>()) {
    final entries = source['tables']! as List<Object?>;
    for (final entry in entries.cast<Map<String, Object?>>()) {
      final table = entry['table']! as Map<String, Object?>;
      if (table['schema'] == 'public') tracked.add(table['name']! as String);
    }
  }

  for (final table in tables) {
    expect(table, matches(r'^[a-z_][a-z0-9_]*$'));
    expect(tracked, isNot(contains(table)), reason: 'Hasura tracks $table');
    final relation = 'public."$table"';
    final columns = await db.execute('''
SELECT quote_ident(attname) FROM pg_attribute
WHERE attrelid = '$relation'::regclass AND attnum > 0 AND NOT attisdropped
  AND attgenerated = '' ORDER BY attnum
''');
    expect(columns, isNotEmpty, reason: table);
    // information_schema.role_table_grants omits PUBLIC and can hide grants
    // to unrelated roles. Include column grants as well as table grants.
    final grants = await db.execute('''
WITH acl AS (
  SELECT relowner, relacl AS permissions FROM pg_class WHERE oid = '$relation'::regclass
  UNION ALL
  SELECT relowner, attacl FROM pg_attribute JOIN pg_class ON attrelid = pg_class.oid
  WHERE attrelid = '$relation'::regclass AND attnum > 0 AND NOT attisdropped
)
SELECT CASE WHEN grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(grantee) END,
       privilege_type
FROM acl CROSS JOIN LATERAL aclexplode(permissions)
WHERE grantee <> relowner AND privilege_type IN ('SELECT','INSERT','UPDATE','DELETE')
''');
    expect(grants, isEmpty, reason: 'Direct privileges on $table');

    // Use a built-in non-owner without application grants. Prove schema access
    // first so a failed role switch or missing USAGE cannot satisfy a probe.
    const switchRole = 'SET LOCAL ROLE pg_read_all_settings';
    await db.runTx((tx) async {
      await tx.execute(switchRole);
      final check = await tx.execute('''
SELECT current_user <> pg_get_userbyid(relowner),
       has_schema_privilege(current_user, 'public', 'USAGE')
FROM pg_class WHERE oid = '$relation'::regclass
''');
      expect(check.single.toList(), [true, true], reason: table);
    });
    for (final sql in [
      'SELECT * FROM $relation LIMIT 0',
      'INSERT INTO $relation DEFAULT VALUES',
      'UPDATE $relation SET ${columns.first.single} = DEFAULT WHERE false',
      'DELETE FROM $relation WHERE false',
    ]) {
      await expectLater(
        db.runTx((tx) async {
          await tx.execute(switchRole);
          await tx.execute(sql);
        }),
        throwsA(
          isA<ServerException>().having((e) => e.code, 'SQLSTATE', '42501'),
        ),
        reason: sql,
      );
    }
  }
}
