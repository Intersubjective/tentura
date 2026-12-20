@Tags(['pg', 'repo-files'])
library;

// B03 (explain reachability and batch people context) regression entrypoint:
// the reachability explanation and the bounded people batch, run beside the
// unchanged person dossier and people list contracts.
import 'package:test/test.dart';

import '../mcp/mcp_people_context_pg_test.dart' as context;
import '../mcp/mcp_people_list_pg_test.dart' as list;
import '../mcp/mcp_person_get_pg_test.dart' as dossier;
import '../mcp/mcp_person_reachability_pg_test.dart' as reachability;

Future<void> main() async {
  await reachability.main();
  await context.main();
  await dossier.main();
  await list.main();
}
