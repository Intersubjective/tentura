import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/shared_activity_controls.dart';

void main() {
  testWidgets('the unread dot has its token size and the primary colour', (
    tester,
  ) async {
    await tester.pumpWidget(activityControlsHost(const TenturaUnreadDot()));
    expectUnreadDot(tester, sharedUnreadDot);
  });

  testWidgets('a ring on the unread dot keeps its outer size', (tester) async {
    const ring = Color(0xff417d79);
    await tester.pumpWidget(
      activityControlsHost(const TenturaUnreadDot(ringColor: ring)),
    );
    expectUnreadDot(tester, sharedUnreadDot, ring: ring);
  });
}
