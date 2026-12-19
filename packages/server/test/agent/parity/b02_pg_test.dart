@Tags(['pg', 'repo-files'])
library;

// B02 (find existing work before drafting) regression entrypoint: Request
// search by content, state and relationship over visible work and own drafts,
// run beside the unchanged Request list contract.
import 'package:test/test.dart';

import '../mcp/mcp_request_search_pg_test.dart' as search;
import '../mcp/mcp_requests_list_pg_test.dart' as list;

Future<void> main() async {
  await search.main();
  await list.main();
}
