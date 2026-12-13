import 'package:test/test.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;

import '../support/transaction_statement_recorder.dart';

void main() {
  test('Drift image DDL quotes the live owner foreign key target', () async {
    final recorder = TransactionStatementRecorder(select: (_, _) => []);
    final db = TenturaDb.forTest(database: recorder);
    addTearDown(db.close);

    await db.createMigrator().createTable(db.images);

    final sql = recorder.statements.single.sql;
    // author_id is a durable storage prefix; owner_id is the FK after erasure.
    expect(
      sql,
      contains(
        RegExp(r'FOREIGN KEY\s*\("?owner_id"?\)\s+REFERENCES "user"\s*\(id\)'),
      ),
      reason: 'image.owner_id must reference the quoted PostgreSQL user table',
    );
    expect(
      sql,
      isNot(
        contains(
          RegExp(
            r'\bREFERENCES\s+(?:(?:"public"|public)\.)?user\b',
            caseSensitive: false,
          ),
        ),
      ),
      reason: 'No image foreign key may target an unquoted reserved word',
    );
  });
}
