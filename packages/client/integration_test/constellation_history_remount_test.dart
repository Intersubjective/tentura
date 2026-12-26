import 'package:integration_test/integration_test.dart';

import 'constellation_interactive_flows_test.dart'
    show registerFieldHistoryRemounts;

// Sibling matrix — isolated QA baseline before viewer-scoped history.
// Chrome (1600×1024 host); each row reboots at the checked logical size.
// Window / locale | Remount Undo | Restored | Redo | Field reload | Cold boot
// 320×568   RU    | enabled      | yes      | off  | Redo on      | restored
// 375×667   RU    | enabled      | yes      | off  | Redo on      | restored
// 1280×800  EN    | enabled      | yes      | off  | Redo on      | restored
// Input: touch long-press drag and tap. Mouse/keyboard bindings unchanged;
// this checks shared history after the drag, not device-specific gestures.
// Surface: Field map and Arrange toolbar; list/cards have no drag history.
// Role/state: viewer moving a contact; Request/Post status and participation
// do not govern a personal layout. Preview/tree use the global request tests.
// Freshness: own write, route replacement, Field refresh, then app restart.
// Network: live QA here; catch-up and delayed accepted/rejected writes in
// the callback ownership and placement generation suites. No remote edit
// is needed to change viewers. No in-memory stack expected across app boots.
//
// The web driver selects whole entry points, not individual test names.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFieldHistoryRemounts();
}
