import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/shared_activity_controls.dart';

const _actor = Profile(id: 'u1', displayName: 'Anna Lee');

Future<void> _pumpTile(
  WidgetTester tester, {
  Profile? actor,
  VoidCallback? onDismiss,
}) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: TenturaResponsiveScope(
      child: Scaffold(
        body: UpdatesFeedTile(
          receipt: AttentionReceipt(
            id: 'update',
            category: 'requestProgress',
            kind: 'roomMessagePosted',
            priority: 'normal',
            title: 'Garden cleanup',
            body: 'A new message',
            actionUrl: '/#/',
            createdAt: DateTime.utc(2026, 6, 19),
            collapsedCount: 1,
            presentationPayloadJson: '{}',
            actorUserId: actor?.id,
            surface: AttentionSurface.activity,
          ),
          actor: actor,
          activityRow: onDismiss != null,
          onDismiss: onDismiss,
          onTap: () {},
          onMarkSeen: () {},
          onMarkUnseen: () {},
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'the feed offers overflow or shared dismiss according to row actions',
    (
      tester,
    ) async {
      final menu = find.byType(PopupMenuButton<void>);
      await _pumpTile(tester);
      expect(find.byType(UpdatesFeedTile), findsOneWidget);
      expect(menu, findsOneWidget);
      expect(sharedDismiss, findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);

      final semantics = tester.ensureSemantics();
      try {
        var dismissals = 0;
        await _pumpTile(tester, onDismiss: () => dismissals++);
        expect(menu, findsNothing);
        expectDismissSemantics(
          tester,
          lookupL10n(const Locale('en')).attentionEventDismiss,
        );
        expectDismissTarget(tester, sharedDismiss);
        await tester.tap(sharedDismiss);
        expect(dismissals, 1);
      } finally {
        semantics.dispose();
      }
    },
  );

  for (final (leading, actor) in [('glyph', null), ('avatar', _actor)]) {
    testWidgets(
      'an unread $leading uses a shared unread dot with a background ring',
      (
        tester,
      ) async {
        await _pumpTile(tester, actor: actor);
        expect(
          find.byType(TenturaAvatar),
          actor == null ? findsNothing : findsOneWidget,
        );
        final dot = find.byKey(UpdatesFeedTile.unreadDotKey);
        expect(dot, findsOneWidget);
        expectUnreadDot(tester, dot, ring: tester.element(dot).tt.bg);
        expect(
          find.descendant(of: dot, matching: sharedUnreadDot, matchRoot: true),
          findsOneWidget,
        );
      },
    );
  }
}
