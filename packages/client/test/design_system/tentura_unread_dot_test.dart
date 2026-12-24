import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/request_attention_predicate.dart';
import 'package:tentura/features/inbox/ui/widget/activity_offer_bounded_shell.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_indicators.dart';

import '../support/shared_activity_controls.dart';

void main() {
  testWidgets('a shared unread dot uses its token size without a ring', (
    tester,
  ) async {
    await tester.pumpWidget(
      activityControlsHost(
        const RequestAttentionIndicators(
          facts: RequestAttentionFacts(
            requestId: 'request',
            unclearedOutcomes: 1,
          ),
        ),
      ),
    );

    expect(sharedUnreadDot, findsOneWidget);
    final dot = tester.widget(sharedUnreadDot);
    await tester.pumpWidget(activityControlsHost(dot));
    expectUnreadDot(tester, sharedUnreadDot);
  });

  testWidgets('a ring on a shared unread dot keeps its outer size', (
    tester,
  ) async {
    const ring = Color(0xff417d79);
    final theme = TenturaTheme.light();
    await tester.pumpWidget(
      activityControlsHost(
        ActivityOfferBoundedShell(
          leading: const Icon(Icons.person_outline),
          headline: 'Anna offered help',
          whyLine: '',
          createdAt: DateTime.utc(2026, 6, 19),
          showUnseenDot: true,
          onBodyTap: () {},
        ),
        theme: theme.copyWith(
          colorScheme: theme.colorScheme.copyWith(surfaceContainerLow: ring),
        ),
      ),
    );

    expect(sharedUnreadDot, findsOneWidget);
    final dot = tester.widget(sharedUnreadDot);
    await tester.pumpWidget(activityControlsHost(dot));
    expectUnreadDot(tester, sharedUnreadDot, ring: ring);
  });
}
