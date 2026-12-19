@Tags(['pg'])
library;

// B07 (resolve a selected circle safely) regression entrypoint: keyed people
// imports with conflicts, previews and limits, keyed contact checks, and the
// unchanged legacy people_add behaviour.

import 'package:test/test.dart';

import '../mcp/mcp_circle_resolve_pg_test.dart' as circle_resolve;
import '../mcp/mcp_contacts_check_pg_test.dart' as contacts_check;
import '../mcp/mcp_people_add_pg_test.dart' as people_add;

Future<void> main() async {
  await circle_resolve.main();
  await contacts_check.main();
  await people_add.main();
}
