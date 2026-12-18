import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('confirmation attribution does not add a separate closure screen', () {
    // Check the source tree rather than depending on Git history in CI. This
    // also sees new, untracked screen files in a developer's working tree.
    final directory = Directory('lib/features/closure/ui/screen');
    final screens = directory
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.path.substring(directory.path.length + 1))
        .where((path) => path.endsWith('.dart'));
    expect(
      screens,
      unorderedEquals([
        'closure_author_screen.dart',
        'closure_helper_screen.dart',
        'closure_review_page.dart',
      ]),
    );
  });
}
