@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../agent/mcp/mcp_pg_fixture.dart';
import '../../support/field_arrange_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('field_case', (fixture) {
  group('Field arrangement use case', () {
    final field = FieldArrangeFixture();
    setUp(() => field.reset(fixture()));
    field.previewTests(field.previewCase);
  });
});
