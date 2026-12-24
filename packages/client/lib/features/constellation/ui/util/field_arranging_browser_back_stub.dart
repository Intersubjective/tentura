import 'package:flutter/foundation.dart' show visibleForTesting;

@visibleForTesting
void Function(bool arranging, void Function()? onPop)? fieldHistoryForTest;

/// No-op off web; the web implementation lives alongside this file.
bool get fieldModalBack => false;

void installFieldArrangingBrowserBack() {}

void onFieldArrangingExitForNavigation() {}

void syncFieldArrangingBrowserBackSentinel({
  required bool arranging,
  required void Function()? onPopWhileArranging,
}) => fieldHistoryForTest?.call(arranging, onPopWhileArranging);

void tearDownFieldArrangingBrowserBackForTest() {
  fieldHistoryForTest = null;
}
