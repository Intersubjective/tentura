@Tags(['pg', 'repo-files'])
library;

// B01 (read actionable Request state) regression entrypoint: the compact
// Request state read with selective, independently paged sections, run beside
// the unchanged request_get contract.
import 'package:test/test.dart';

import '../mcp/mcp_request_get_pg_test.dart' as detail;
import '../mcp/mcp_request_state_pg_test.dart' as state;

Future<void> main() async {
  await state.main();
  await detail.main();
}
