@Tags(['pg', 'multi-connection', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_request_lifecycle_inventory_test.dart' as inventory;
import '../requests/mcp_request_archive_pg_test.dart' as archive;
import '../requests/mcp_request_cancel_pg_test.dart' as cancel;
import '../requests/mcp_request_close_now_pg_test.dart' as close;
import '../requests/mcp_request_delete_pg_test.dart' as deletion;
import '../requests/mcp_request_edit_pg_test.dart' as edit;
import '../requests/mcp_request_extend_pg_test.dart' as extend;
import '../requests/mcp_request_lifecycle_denial_pg_test.dart' as denial;
import '../requests/mcp_request_lifecycle_race_pg_test.dart' as race;
import '../requests/mcp_request_media_set_pg_test.dart' as media;
import '../requests/mcp_request_media_stage_pg_test.dart' as stage;
import '../requests/mcp_request_reopen_pg_test.dart' as reopen;
import '../requests/mcp_request_status_pg_test.dart' as status;

Future<void> main() async {
  await inventory.main();
  await stage.main();
  await media.main();
  await edit.main();
  await status.main();
  await archive.main();
  await cancel.main();
  await extend.main();
  await close.main();
  await reopen.main();
  await deletion.main();
  await race.main();
  await denial.main();
}
