import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/features/inbox/ui/widget/activity_offer_bounded_shell.dart';
import 'package:tentura/features/inbox/ui/widget/attention_mini_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/shared_activity_controls.dart';

void main() {
  testWidgets('a shared dismiss button is a single named 48dp tap target', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      var presses = 0;
      await tester.pumpWidget(
        activityControlsHost(
          ActivityOfferBoundedShell(
            leading: const Icon(Icons.person_outline),
            headline: 'Anna offered help',
            whyLine: '',
            createdAt: DateTime.utc(2026, 6, 19),
            showUnseenDot: false,
            onBodyTap: () {},
            onDismiss: () => presses++,
          ),
        ),
      );

      expect(sharedDismiss, findsOneWidget);
      final button = tester.widget(sharedDismiss);
      await tester.pumpWidget(activityControlsHost(button));

      expectDismissTarget(tester, sharedDismiss);
      expectDismissSemantics(
        tester,
        lookupL10n(const Locale('en')).inboxDismissTooltip,
      );
      expect(
        tester.widget<IconButton>(_closeButton).color,
        tester.element(sharedDismiss).tt.textFaint,
      );
      await tester.tap(sharedDismiss);
      expect(presses, 1);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('a shared dismiss button paints default and emphasised colors', (
    tester,
  ) async {
    const label = 'Dismiss help offer';
    await tester.pumpWidget(
      activityControlsHost(
        SizedBox(
          width: 400,
          child: AttentionMiniCard(
            receipt: AttentionReceipt(
              id: 'offer',
              category: 'requestProgress',
              kind: 'helpOfferSubmitted',
              priority: 'normal',
              title: 'Offered help',
              body: '',
              actionUrl: '/#/',
              createdAt: DateTime.utc(2026, 6, 19),
              collapsedCount: 1,
              presentationPayloadJson: '{}',
              surface: AttentionSurface.activity,
            ),
            actor: null,
            dismissLabel: label,
            onDismiss: () {},
          ),
        ),
      ),
    );

    expect(sharedDismiss, findsOneWidget);
    final tt = tester.element(sharedDismiss).tt;
    expect(_emphasised(tester.widget(sharedDismiss)), isFalse);
    expect(tester.widget<IconButton>(_closeButton).color, tt.textFaint);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(sharedDismiss));
    addTearDown(mouse.removePointer);
    await tester.pump();

    expect(_emphasised(tester.widget(sharedDismiss)), isTrue);
    expect(tester.widget<IconButton>(_closeButton).color, tt.text);
  });
}

final _closeButton = find.descendant(
  of: sharedDismiss,
  matching: find.byType(IconButton),
);

// Read the public component option from the mounted instance so the fixture
// remains compilable while the design-system class is still absent.
bool _emphasised(Widget button) {
  // ignore: avoid_dynamic_calls
  return (button as dynamic).emphasised as bool;
}
