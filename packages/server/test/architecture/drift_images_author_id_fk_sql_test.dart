import 'dart:io';

import 'package:test/test.dart';

/// tentura-nyr: Drift-generated `CREATE TABLE` for `image` must not emit
/// `REFERENCES user (id)` — `user` is a reserved keyword in PostgreSQL.
///
/// The uploader FK moved from `author_id` to the generated `owner_id` column
/// (m0385): `author_id` keeps the original storage prefix after erasure, and
/// `owner_id` is NULL once the image is retained. The table-level FK is quoted
/// in the table definition, so both the table source and the generated block
/// are checked.
void main() {
  final generated = File('lib/data/database/tentura_db.g.dart');
  final tableSource = File('lib/data/database/table/images.dart');
  assert(generated.existsSync(), 'run from packages/server');
  assert(tableSource.existsSync(), 'run from packages/server');

  test('Images table never emits an unquoted reference to user', () {
    final source = generated.readAsStringSync();
    final imagesTable = RegExp(
      r'class \$ImagesTable extends Images[\s\S]*?(?=\nclass \$)',
    ).firstMatch(source);
    expect(imagesTable, isNotNull, reason: 'missing \$ImagesTable block');
    expect(
      imagesTable!.group(0)!,
      isNot(contains('REFERENCES user (id)')),
      reason: 'unquoted REFERENCES user breaks Postgres CREATE TABLE for image',
    );
  });

  test('Images.owner_id FK constraint quotes the user table', () {
    final definition = tableSource.readAsStringSync();
    expect(
      definition,
      contains('FOREIGN KEY (owner_id) REFERENCES "user" (id)'),
      reason: 'the uploader FK must reference public."user" explicitly',
    );
    expect(
      definition,
      isNot(contains('REFERENCES user (id)')),
      reason: 'unquoted REFERENCES user breaks Postgres CREATE TABLE for image',
    );
  });
}
