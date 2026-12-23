import 'package:test/test.dart';

import 'raw_sql_literals.dart';

void main() {
  RawSqlCall read(String body, {String declarations = '', String other = ''}) =>
      readRawSql(
        {
          'a.dart':
              'class Repo { $declarations '
              'void run(String id, int limit, bool flag, String word) '
              '{ $body } }',
          'b.dart': other,
        },
        values: {'Status.open.code': 7},
      ).single;

  test('joins adjacent, concatenated and constant-interpolated literals', () {
    const kinds = r'const _kinds = "1, 2"; const _where = "kind IN ($_kinds)";';
    expect(
      read("db.customSelect('SELECT a ' 'FROM t');").sql,
      'SELECT a FROM t',
    );
    expect(
      read("db.customSelect('SELECT a ' + 'FROM t');").sql,
      'SELECT a FROM t',
    );
    expect(
      read(
        r"db.customSelect('SELECT ${Status.open.code} WHERE $_where');",
        declarations: 'static $kinds'.replaceFirst('; const', '; static const'),
      ).sql,
      'SELECT 7 WHERE kind IN (1, 2)',
    );
    expect(
      read(
        'db.customSelect(Sql.all);',
        other: "class Sql { static const all = 'SELECT 1'; }",
      ).sql,
      'SELECT 1',
    );
    expect(
      read("final sql = 'SELECT 1'; db.customSelect(sql);").sql,
      'SELECT 1',
    );
  });

  test('reports text that depends on runtime values', () {
    for (final body in [
      r"db.customSelect('SELECT $word');",
      "db.customSelect(flag ? 'SELECT 1' : 'SELECT 2');",
      "var sql = 'SELECT 1'; sql += word; db.customSelect(sql);",
    ]) {
      expect(
        // A constant of the same name elsewhere must not hide the parameter.
        read(body, other: "const word = 'x';").skipReason,
        RawSqlSkip.runtimeText,
        reason: body,
      );
    }
  });

  test('tells utility statements from query statements', () {
    expect(
      read("db.customStatement('SET LOCAL lock_timeout = 1');").skipReason,
      RawSqlSkip.notPreparable,
    );
    expect(
      read(
        r"db.customStatement('-- why\nWITH a AS (SELECT 1) SELECT 1');",
      ).skipReason,
      isNull,
    );
  });

  test('declares bind types as drift_postgres sends them', () {
    final call = read(
      """
db.customSelect('SELECT 1', variables: [
        Variable<String>(id), Variable.withInt(limit), Variable(word),
        Variable(TypedValue(Type.timestampTz, now)),
        Variable(ids, PgTypes.textArray), _at(now), Variable(now),
      ]);""",
      declarations:
          'Variable _at(DateTime d) => '
          'Variable(PgDateTime(d), PgTypes.timestampWithTimezone);',
    );
    expect(call.parameterTypes, [
      'text', 'bigint', 'text', 'timestamptz', 'text[]', 'timestamptz', //
      'unknown',
    ]);
    expect(call.bindCount, 7);
    expect(
      read(
        "db.customStatement('SELECT 1', [id, limit, flag]);",
      ).parameterTypes,
      ['text', 'bigint', 'boolean'],
    );
    expect(
      read(
        "db.customSelect('SELECT 1', variables: [for (final x in y) x]);",
      ).bindCount,
      isNull,
    );
  });
}
