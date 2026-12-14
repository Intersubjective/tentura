@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../agent/mcp/mcp_pg_fixture.dart';
import '../support/field_arrange_client_job.dart';
import '../support/field_arrange_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('field_parity', (fixture) {
  group('Field arrangement client parity', () {
    final field = FieldArrangeFixture();
    setUp(() => field.reset(fixture()));
    for (final count in [2, 3]) {
      test(
        'by_tags matches the client Rearrange by tags job for $count overlapping circles',
        () async {
          final expected = await clientTagWrites(field, twoTags: count == 2);
          final plan = await field.previewCase();
          expectFieldPositions(plan.positions, expected);
          if (count == 2) {
            expect(expected.values.toSet(), hasLength(expected.length));
          }
        },
      );
    }
  });
});
