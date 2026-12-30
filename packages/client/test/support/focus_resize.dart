import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/statement_browser_support.dart'
    show resizeViewport;
import 'keyboard_focus.dart';

const boundaryWidths = [599, 600, 599, 839, 840, 839];

/// Run the same assertions in an app widget test and in Chrome. Identify a
/// control by its role, not the identity of a possibly rebuilt FocusNode.
Future<void> checkResize(
  WidgetTester tester, {
  required String surface,
  required Finder control,
  required Object? Function() read,
  required Iterable<Size> sizes,
  Future<void> Function()? settle,
  void Function(Size)? layout,
}) async {
  bool focused() => ownsPrimaryFocus(control) || labelHasPrimaryFocus(control);
  expect(focused(), isTrue, reason: '$surface must start on $control');
  final before = read();
  final view = tester.view;
  final original = view.physicalSize;
  final ratio = view.devicePixelRatio;
  try {
    for (final size in sizes) {
      if (size.isEmpty) throw ArgumentError.value(size, 'size', surface);
      final where = '$surface ${size.width.toInt()}x${size.height.toInt()}';
      await resizeViewport(tester, size);
      await (settle?.call() ?? tester.pump());
      expect(tester.takeException(), isNull, reason: '$where layout');
      expect(focused(), isTrue, reason: '$where focus moved from $control');
      expect(read(), equals(before), reason: '$where state changed');
      layout?.call(size);
    }
  } finally {
    // resizeViewport's teardown is too late for a caller that continues
    // navigating (or runs a second probe) in the same journey.
    if (view.physicalSize != original || view.devicePixelRatio != ratio) {
      view
        ..devicePixelRatio = ratio
        ..physicalSize = original;
      await (settle?.call() ?? tester.pump());
    }
  }
}
