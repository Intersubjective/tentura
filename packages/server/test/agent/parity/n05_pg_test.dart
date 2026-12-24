@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_account_security_exclusions_pg_test.dart' as security;
import '../mcp/mcp_availability_pg_test.dart' as availability;
import '../mcp/mcp_cooperation_controls_inventory_test.dart' as inventory;
import '../mcp/mcp_cooperation_controls_safety_pg_test.dart' as safety;
import '../mcp/mcp_notification_preferences_pg_test.dart' as notifications;
import '../mcp/mcp_personal_settings_pg_test.dart' as settings;
import '../posts/mcp_post_pin_pg_test.dart' as pins;
import '../trust/mcp_block_preview_pg_test.dart' as preview;
import '../trust/mcp_block_promote_pg_test.dart' as promote;
import '../trust/mcp_blocks_read_pg_test.dart' as blocks;
import '../trust/mcp_noisy_wall_pg_test.dart' as wall;

Future<void> main() async {
  group('Personal cooperation inventory and guide', inventory.main);
  await settings.main();
  await availability.main();
  await notifications.main();
  await wall.main();
  await blocks.main();
  await preview.main();
  await promote.main();
  await pins.main();
  await safety.main();
  await security.main();
}
