// Scoped web runner entry point for the grouped Field reload matrix.
//
// Chrome, 2026-12-17: Fit All kept both names and grouped Requests inside
// the safe rect. Opening and closing search preserved scale and world positions.
// Each size was emulated before a real document reload on the same QA graph:
//   320×568 RU  — passed
//   375×667 RU  — passed
//   1280×800 EN — passed
// Run all three from the repository root:
// scripts/run_client_integration_web_local.sh --browser-dimension 375x667 \
//   integration_test/constellation_grouped_field_reload.dart
import 'constellation_field_cold_reload_frames_every_node_test.dart'
    show runFieldReloadTests;

Future<void> main() => runFieldReloadTests(groupedOnly: true);
