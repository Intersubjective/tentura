import 'constellation_sheet_frames_web_test.dart'
    show runActionableFieldPreviewBrowserTests;

// Standalone entry point for the actionable preview journeys, without the
// legacy sheet geometry and paging checks in the complete sheet suite.
Future<void> main() => runActionableFieldPreviewBrowserTests();
