import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/ui/widget/activity_row.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/unread_title_expectations.dart';
import '../../support/activity_stream_row_fixtures.dart';
import '../../support/phone_surface.dart';
import '../../support/photo_corner_expectations.dart';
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
  bool? activityRow,
  AttentionReceipt? receipt,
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
            receipt:
                receipt ??
                AttentionReceipt(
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
            activityRow: activityRow ?? (onDismiss != null),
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

String _copy(WidgetTester tester, Finder finder) {
  final text = tester.widget<Text>(finder);
  return text.data ?? text.textSpan!.toPlainText();
}

Finder _decisionDot() => find.byWidgetPredicate(
  (widget) => switch (widget) {
    DecoratedBox(decoration: BoxDecoration(:final color, :final shape)) =>
      shape == BoxShape.circle && color != null,
    _ => false,
  },
  description: 'solid circular marker',
);

void main() {
  for (final phone in [true, false]) {
    testWidgets(
      'previous-year age fits with large Russian text (phone: $phone)',
      (tester) async {
        if (phone) await usePhoneSurface(tester);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        RelativeTimestampTicker.debugClock = () => DateTime(2027);
        addTearDown(() => RelativeTimestampTicker.debugClock = null);
        await _pumpTile(tester, locale: const Locale('ru'), inset: !phone);
        final date = find.textContaining('2026');
        expect(date, findsOneWidget);
        expect(
          tester
              .renderObject<RenderParagraph>(
                find.descendant(of: date, matching: find.byType(RichText)),
              )
              .didExceedMaxLines,
          isFalse,
        );
        final tile = tester.getRect(find.byType(UpdatesFeedTile));
        expect(tester.getRect(date).intersect(tile), tester.getRect(date));
        expect(tester.takeException(), isNull);
      },
    );
  }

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

  group('Activity offer rows', () {
    final now = DateTime.utc(2026, 12, 15, 12);
    final age = find.textContaining(RegExp(r'\b7(?:m\b|\s|$)'));
    final title = find.text(activityOfferTitle);
    final dismiss = find.byType(TenturaDismissButton);
    final chevron = find.byIcon(Icons.chevron_right);
    setUp(() => RelativeTimestampTicker.debugClock = () => now);
    tearDown(() => RelativeTimestampTicker.debugClock = null);

    testWidgets('actor and verb precede the Request title and age-led meta', (
      tester,
    ) async {
      await _pumpTile(
        tester,
        actor: activityOfferActor,
        receipt: activityOfferReceipt(
          createdAt: now.subtract(const Duration(minutes: 7)),
        ),
        activityRow: true,
        onDismiss: () {},
      );

      final headline = find.textContaining('Anna Visser offered help');
      expect(headline, findsOneWidget);
      expect(title, findsOneWidget);
      expect(age, findsOneWidget);
      expect(_copy(tester, headline), isNot(contains('7')));
      expect(
        tester.getTopLeft(headline).dy,
        lessThan(tester.getTopLeft(title).dy),
      );
      final meta = find.byKey(ActivityRowMeta.ageKey);
      expect(
        find.descendant(of: meta, matching: age, matchRoot: true),
        findsOneWidget,
        reason: 'The age is part of the metadata line, not standalone text',
      );
      expect(_copy(tester, age), startsWith('7'));
      expect(tester.getTopLeft(title).dy, lessThan(tester.getTopLeft(meta).dy));
      expect(
        tester.getTopLeft(meta).dx,
        closeTo(tester.getTopLeft(title).dx, 1),
      );
      final avatar = find.byType(TenturaAvatar);
      expect(avatar, findsOneWidget);
      expect(
        tester.getSize(avatar).width,
        tester.element(avatar).tt.avatarSize,
      );
      expect(
        tester.getRect(avatar).right,
        lessThan(tester.getTopLeft(headline).dx),
      );
    });

    testWidgets('a Request photo precedes the only trailing action', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final receipt = activityOfferReceipt(
        createdAt: now,
        actor: null,
        withPhoto: true,
      );
      await _pumpTile(
        tester,
        receipt: receipt,
        activityRow: true,
        locale: locale,
        onDismiss: () {},
      );

      final glyph = find.byIcon(TenturaIcons.send);
      expect(glyph, findsOneWidget);
      expect(
        tester.getRect(glyph).right,
        lessThan(tester.getTopLeft(title).dx),
      );
      expect(find.byType(TenturaAvatar), findsNothing);
      expect(dismiss, findsOneWidget);
      expect(chevron, findsNothing);
      final thumbnail = find.byType(TenturaPhoto);
      expect(thumbnail, findsOneWidget);
      expect(
        tester.getTopLeft(thumbnail).dx,
        lessThan(tester.getTopLeft(dismiss).dx),
      );

      expect(
        tester.getTopLeft(thumbnail).dx,
        greaterThan(tester.getTopLeft(title).dx),
      );
      final clip = tester.widget<ClipRRect>(
        find.descendant(of: thumbnail, matching: find.byType(ClipRRect)),
      );

      await _pumpTile(
        tester,
        activityRow: true,
        locale: locale,
        receipt: receipt.copyWith(beaconImageId: null),
        onDismiss: () {},
      );
      expect(title, findsOneWidget);
      expect(dismiss, findsOneWidget);
      expect(thumbnail, findsNothing);
      expect(chevron, findsNothing);
      expect(tester.takeException(), isNull);
      expect(clip.clipBehavior, isNot(Clip.none));
      expect(clip.borderRadius, BorderRadius.circular(TenturaRadii.thumbnail));
    });

    testWidgets('thumbnail corners match the clip and hairline in Activity', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await _pumpTile(
        tester,
        receipt: activityOfferReceipt(createdAt: now, withPhoto: true),
        actor: activityOfferActor,
        activityRow: true,
        onDismiss: () {},
        locale: const Locale('ru'),
      );

      final photo = find.byType(TenturaPhoto);
      expect(photo, findsOneWidget);
      expect(title, findsOneWidget);
      expect(tester.takeException(), isNull);
      expectRowThumbnailGeometry(
        tester,
        photo: photo,
        title: title,
        trailingAction: dismiss,
      );
      expectThumbnailCorners(tester, photo);
    });

    for (final language in ['en', 'ru']) {
      testWidgets(
        'a pending offer opens for review instead of dismissing ($language)',
        (
          tester,
        ) async {
          var opened = 0;
          await _pumpTile(
            tester,
            actor: activityOfferActor,
            receipt: activityOfferReceipt(
              createdAt: now.subtract(const Duration(minutes: 7)),
              pending: true,
              withPhoto: language == 'en',
            ),
            activityRow: true,
            locale: Locale(language),
            onTap: () => opened++,
          );

          final request = find.text('Repair the gate');
          final waiting = activityWaitingText(language);
          expect(request, findsOneWidget);
          expect(dismiss, findsNothing);
          expect(find.byIcon(Icons.close), findsNothing);
          expect(waiting, findsOneWidget);
          if (language == 'ru') {
            expect(
              _copy(tester, waiting),
              contains(RegExp('ваш[^ ]* ответ', caseSensitive: false)),
            );
          }
          expect(
            tester.getTopLeft(waiting).dy,
            greaterThan(tester.getTopLeft(request).dy),
          );
          final waitingRect = tester.getRect(waiting);
          final dot = _decisionDot();
          final dotsByWaiting = tester.widgetList<DecoratedBox>(dot).where((
            widget,
          ) {
            final marker = find.byWidget(widget);
            final decoration = widget.decoration as BoxDecoration;
            final rect = tester.getRect(marker);
            return decoration.color == tester.element(marker).tt.attention &&
                rect.left >= waitingRect.right &&
                rect.top < waitingRect.bottom &&
                rect.bottom > waitingRect.top;
          });
          expect(
            dotsByWaiting,
            hasLength(1),
            reason:
                'The attention dot follows the decision text on the same line',
          );
          expect(chevron, findsOneWidget);
          expect(
            tester.getTopLeft(chevron).dx,
            greaterThan(tester.getTopLeft(waiting).dx),
          );

          if (language == 'en') {
            final thumbnail = find.byType(TenturaPhoto);
            expect(thumbnail, findsOneWidget);
            expect(
              tester.getTopLeft(thumbnail).dx,
              lessThan(tester.getTopLeft(chevron).dx),
            );
          }

          final rowBounds = tester.getRect(find.byType(UpdatesFeedTile));
          for (final (area, point) in [
            ('Request title', tester.getCenter(request)),
            ('decision metadata', tester.getCenter(waiting)),
            ('trailing chevron', tester.getCenter(chevron)),
            (
              'row padding below the text',
              Offset(rowBounds.center.dx, rowBounds.bottom - 2),
            ),
          ]) {
            opened = 0;
            await tester.tapAt(point);
            expect(
              opened,
              1,
              reason: 'One tap on the $area opens the row once',
            );
          }
        },
      );
    }
  });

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
          final items = overflowMenuRows;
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
        expect(overflowMenuRows, findsNothing);
        expect((markedSeen, markedUnseen), (0, 0));
      },
    );
  });

  testWidgets(
    'the feed offers overflow or shared dismiss according to row actions',
    (
      tester,
    ) async {
      final menu = overflowMenuButton;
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
          'Dismiss: Garden cleanup',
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
      'an unread $leading row has the shared unread dot after its headline',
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
        expectUnreadDot(tester, dot);
        expectDotAfterTitle(tester, dot);
        expect(
          find.descendant(of: dot, matching: sharedUnreadDot, matchRoot: true),
          findsOneWidget,
        );
      },
    );
  }
}
