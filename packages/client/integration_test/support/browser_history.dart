import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'e2e_test_helpers.dart';

Uri browserRoute() {
  final location = Uri.parse(web.window.location.href);
  return location.fragment.startsWith('/')
      ? Uri.parse(location.fragment)
      : Uri(
          path: location.path,
          query: location.hasQuery ? location.query : null,
        );
}

// Require a real traversal, so a debounced autosave on an editor the browser
// never tried to leave cannot satisfy the failed-save assertions.
Future<void> browserBack(WidgetTester tester) async {
  var traversed = false;
  final listener = web.window.onPopState.listen((_) => traversed = true);
  try {
    web.window.history.back();
    await pumpUntil(tester, () => traversed, label: 'browser Back popstate');
  } finally {
    await listener.cancel();
  }
}
