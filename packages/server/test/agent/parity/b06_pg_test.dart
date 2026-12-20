@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../posts/mcp_post_draft_pg_test.dart' as draft;
import '../posts/mcp_post_publish_pg_test.dart' as publish;
import '../posts/mcp_post_reads_pg_test.dart' as reads;

Future<void> main() async {
  await draft.main();
  await reads.main();
  await publish.main();
}
