import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/popup_menu_geometry.dart';
import '../../support/shared_activity_controls.dart';

const _actor = Profile(id: 'u1', displayName: 'Anna Lee');

Future<void> _pumpTile(
  WidgetTester tester, {
  Profile? actor,
  VoidCallback? onDismiss,
  VoidCallback? onMarkSeen,
  VoidCallback? onMarkUnseen,
  VoidCallback? onTap,
  DateTime? seenAt,
  DateTime? clearedAt,
  bool unreadView = false,
  Locale? locale,
  bool inset = false,
}) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    locale: locale,
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: TenturaResponsiveScope(
      child: Scaffold(
        body: Padding(
          padding: inset
              ? const EdgeInsets.fromLTRB(260, 4, 32, 0)
              : EdgeInsets.zero,
          child: UpdatesFeedTile(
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
              seenAt: seenAt,
              clearedAt: clearedAt,
            ),
            actor: actor,
            activityRow: onDismiss != null,
            onDismiss: onDismiss,
            unreadView: unreadView,
            onTap: onTap ?? () {},
            onMarkSeen: onMarkSeen ?? () {},
            onMarkUnseen: onMarkUnseen ?? () {},
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'holding an unread update opens actions at the tile and marks it read',
    (
      tester,
    ) async {
      var marked = 0;
      await _pumpTile(tester, inset: true, onMarkSeen: () => marked++);
      final tile = find.byType(UpdatesFeedTile);
      final copy = L10n.of(tester.element(tile))!;
      final markRead = find.text(copy.updatesMarkSeen);
      final anchor = tester.getRect(tile);
      final overlay = tester.getRect(find.byType(Overlay).first);
      final press = tester.getCenter(find.text('Garden cleanup'));
      await tester.longPressAt(press);
      await tester.pumpAndSettle();
      final menu = popupMenuRect(tester, markRead);
      expectPopupAtAnchor(menu, anchor, overlay);
      expect(menu.right, closeTo(anchor.right, 1));
      expect((menu.topLeft - press).distance, greaterThan(8));
      expect(find.text(copy.updatesMarkUnseen), findsNothing);
      expect(marked, 0);
      await tester.tap(markRead);
      await tester.pumpAndSettle();
      expect(marked, 1);
      expect(markRead, findsNothing);
    },
  );

  group('Update row actions', () {
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    final now = DateTime.utc(2026, 6, 19);
    for (final (state, seenAt, clearedAt, labels) in [
      ('unread', null, null, [l10n.updatesMarkSeen]),
      (
        'read and awaiting dismissal',
        now,
        null,
        [l10n.attentionEventDismiss, l10n.updatesMarkUnseen],
      ),
      ('read and dismissed', now, now, [l10n.updatesMarkUnseen]),
    ]) {
      testWidgets(
        'holding, overflow and hover More show the same ordered actions for $state rows',
        (tester) async {
          await usePhoneSurface(tester);
          var markedSeen = 0;
          var markedUnseen = 0;
          await _pumpTile(
            tester,
            locale: locale,
            seenAt: seenAt,
            clearedAt: clearedAt,
            unreadView: clearedAt == null,
            onMarkSeen: () => markedSeen++,
            onMarkUnseen: () => markedUnseen++,
          );
          final headline = find.text('Garden cleanup');
          final overflow = find.byTooltip(l10n.updatesRowMenuTooltip);
          final items = find.byType(PopupMenuItem<void>);
          expect(overflow, findsOneWidget);
          expect(items, findsNothing);

          final openMenus = <String, Future<void> Function()>{
            'hold': () => tester.longPressAt(tester.getCenter(headline)),
            'overflow': () => tester.tap(overflow),
            'hover More': () async {
              final more = find.byIcon(Icons.more_horiz);
              expect(more, findsNothing);
              final mouse = await tester.createGesture(
                kind: PointerDeviceKind.mouse,
              );
              await mouse.addPointer(location: tester.getCenter(headline));
              addTearDown(mouse.removePointer);
              await tester.pump();
              expect(more, findsOneWidget);
              final point = tester.getCenter(more);
              await mouse.moveTo(point);
              await mouse.down(point);
              await mouse.up();
            },
          };
          for (final menu in openMenus.entries) {
            await menu.value();
            await tester.pumpAndSettle();
            expect(
              tester
                  .widgetList<Text>(
                    find.descendant(of: items, matching: find.byType(Text)),
                  )
                  .map((text) => text.data),
              orderedEquals(labels),
              reason: menu.key,
            );
            final before = (markedSeen, markedUnseen);
            await tester.tap(find.text(labels.last));
            await tester.pumpAndSettle();
            expect(
              (markedSeen, markedUnseen),
              seenAt == null
                  ? (before.$1 + 1, before.$2)
                  : (before.$1, before.$2 + 1),
              reason: menu.key,
            );
            expect(items, findsNothing);
          }
          expect((markedSeen, markedUnseen), seenAt == null ? (3, 0) : (0, 3));
        },
      );
    }

    testWidgets(
      'a primary tap opens the update without a menu or mark action',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        var opened = 0;
        var markedSeen = 0;
        var markedUnseen = 0;
        await _pumpTile(
          tester,
          locale: locale,
          onTap: () => opened++,
          onMarkSeen: () => markedSeen++,
          onMarkUnseen: () => markedUnseen++,
        );

        await tester.tap(find.text('Garden cleanup'));
        await tester.pumpAndSettle();

        expect(opened, 1);
        expect(find.byType(PopupMenuItem<void>), findsNothing);
        expect((markedSeen, markedUnseen), (0, 0));
      },
    );
  });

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
