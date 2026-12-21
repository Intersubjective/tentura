@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../evals/first_circle_db_grader_pg_test.dart' as replay;
import '../evals/first_circle_grader_test.dart' as grader;
import '../evals/first_circle_resume_pg_test.dart' as resume;

// The first real circle: an organizer's 25 synthetic contacts, one activity,
// an approved selection with an exception, personal links, tags, notes, one
// private Post draft and a sandbox external draft, replayed over HTTP MCP
// against real PostgreSQL.
//
// - grader: the scenario fixture (25 people on reserved domains, one
//   activity, labeled selection) and the transcript grade (PASS for the good
//   session, FAIL for sending without approval, publishing, admitting,
//   befriending and sharing a Request).
// - replay: links only for approved people and correctly paired, one private
//   Post draft, no connector data in any table, zero unauthorized effects
//   and the organizer's app reads matching MCP.
// - resume: a stop after every step resumed under the same run_key without
//   duplicates, an unknown external draft outcome and the organizer's app
//   edits reported as conflicts and kept.
//
// Run as their own entry points rather than through this file:
// - test/agent/evals/agent_evals_cli_test.dart (the first-circle dry-run plan
//   and unknown-scenario exit) spawns the eval CLI.
// - test/agent/mcp/mcp_coverage_inventory_test.dart (the B14 section of
//   docs/plans/mcp-coverage.md and its measured metrics) checks
//   documentation state.
// - packages/client/integration_test/first_circle_web_test.dart (the invitee
//   redeems and responds in the browser, the manual baseline and timings)
//   runs via scripts/run_client_integration_web_local.sh.
Future<void> main() async {
  group('first-circle fixture and transcript grading', grader.main);
  await replay.main();
  await resume.main();
}
