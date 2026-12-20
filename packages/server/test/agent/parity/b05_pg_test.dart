@Tags(['pg'])
library;

// B05 (prepare real Request drafts) regression entrypoint: draft with timing
// and requirements, edit in place, private preview, resume under another
// grant, discard and publish, each replayed without duplicate drafts,
// publication or delivery.
import 'package:test/test.dart';

import '../requests/mcp_request_discard_pg_test.dart' as discard;
import '../requests/mcp_request_draft_pg_test.dart' as draft;
import '../requests/mcp_request_publish_pg_test.dart' as publish;

Future<void> main() async {
  await draft.main();
  await publish.main();
  await discard.main();
}
