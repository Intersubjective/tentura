@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_request_forward_candidates_pg_test.dart' as candidates;
import '../requests/mcp_request_share_pg_test.dart' as share;

Future<void> main() async {
  await candidates.main();
  await share.main();
}
