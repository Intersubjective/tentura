import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/bubble_touch.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  _MockProfileCubit(this.profile);

  final Profile profile;

  @override
  ProfileState get state => ProfileState(profile: profile);

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.empty();
}

class _MockPresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.empty();
}

void main() {
  const viewer = Profile(id: 'me', displayName: 'Me');
  final createdAt = DateTime.utc(2026, 6, 30, 12);

  Future<void> pumpTile(
    WidgetTester tester, {
    required RoomMessage message,
    void Function(RoomMessage message)? onReplyPressed,
    void Function(RoomMessage message)? onActionsPressed,
    Future<void> Function(String messageId, String emoji)? onToggleReaction,
    bool withActions = true,
    bool withReaction = true,
    Size size = const Size(900, 600),
  }) async {
    final profileCubit = _MockProfileCubit(viewer);
    final presenceCubit = _MockPresenceCubit();

    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(value: profileCubit),
          BlocProvider<PresenceCubit>.value(value: presenceCubit),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Center(
              child: RoomMessageTile(
                message: message,
                myProfile: viewer,
                onActionsPressed: withActions
                    ? onActionsPressed ?? (_) {}
                    : null,
                onReplyPressed: onReplyPressed,
                onToggleReaction: withReaction
                    ? onToggleReaction ?? (_, _) async {}
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // The bubble's own enter/exit hover region: an ancestor of the bubble's
  // press-scale transform. Scoped so other pointer regions in the tile (e.g.
  // the tappable author avatar's InkWell) do not count.
  Finder hoverToolbarMouseRegion() => find.ancestor(
    of: find.byKey(TestIds.key(TestIds.roomMessageBubblePressScale)),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is MouseRegion &&
          widget.onEnter != null &&
          widget.onExit != null,
    ),
  );

  Future<void> hoverBubble(WidgetTester tester) async {
    final hoverTarget = hoverToolbarMouseRegion();
    expect(hoverTarget, findsOneWidget);
    final center = tester.getCenter(hoverTarget);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: center);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(center);
    await tester.pumpAndSettle();
  }

  testWidgets('hover toolbar shows Reply for server messages', (tester) async {
    final l10n = lookupL10n(const Locale('en'));
    RoomMessage? replied;
    await pumpTile(
      tester,
      message: RoomMessage(
        id: 'm1',
        beaconId: 'b1',
        authorId: viewer.id,
        author: viewer,
        body: 'Hello',
        createdAt: createdAt,
      ),
      onReplyPressed: (m) => replied = m,
    );

    await hoverBubble(tester);

    final replyButton = find.byTooltip(l10n.beaconRoomActionReply);
    expect(replyButton, findsOneWidget);
    await tester.tap(replyButton);
    expect(replied?.id, 'm1');
  });

  testWidgets('hover toolbar hides Reply for local pending messages', (
    tester,
  ) async {
    final l10n = lookupL10n(const Locale('en'));
    await pumpTile(
      tester,
      message: RoomMessage(
        id: 'local:pending',
        beaconId: 'b1',
        authorId: viewer.id,
        author: viewer,
        body: 'Sending…',
        createdAt: createdAt,
      ),
      onReplyPressed: (_) {},
    );

    await hoverBubble(tester);

    expect(find.byTooltip(l10n.beaconRoomActionReply), findsNothing);
  });

  testWidgets('hover heart opens the reaction picker instead of reacting', (
    tester,
  ) async {
    final l10n = lookupL10n(const Locale('en'));
    final toggled = <(String, String)>[];
    var actionsCount = 0;
    await pumpTile(
      tester,
      message: RoomMessage(
        id: 'm1',
        beaconId: 'b1',
        authorId: 'other',
        author: const Profile(id: 'other', displayName: 'Other'),
        body: 'Hello',
        createdAt: createdAt,
      ),
      onActionsPressed: (_) => actionsCount++,
      onToggleReaction: (id, emoji) async => toggled.add((id, emoji)),
    );

    await hoverBubble(tester);
    await tester.tap(find.byTooltip(l10n.beaconRoomReactionAddTooltip));
    await tester.pumpAndSettle();

    expect(toggled, isEmpty);
    expect(actionsCount, 0);
    expect(find.text(l10n.beaconRoomReactionPickerHint), findsOneWidget);

    const pray = '\u{1F64F}';
    await tester.tap(find.text(pray));
    await tester.pumpAndSettle();

    expect(toggled, [('m1', pray)]);
    expect(find.text(l10n.beaconRoomReactionPickerHint), findsNothing);
  });

  RoomMessage peerMessage() => RoomMessage(
    id: 'm1',
    beaconId: 'b1',
    authorId: 'other',
    author: const Profile(id: 'other', displayName: 'Other'),
    body: 'I can bring the ladder on Saturday morning',
    createdAt: createdAt,
  );

  for (final delay in const [Duration.zero, Duration(milliseconds: 300)]) {
    testWidgets(
      'a mouse hover at the touch point ${delay.inMilliseconds} ms after a '
      'touch tap shows no toolbar',
      (tester) async {
        await pumpTile(
          tester,
          message: peerMessage(),
          onReplyPressed: (_) {},
        );
        final point = tester.getCenter(anyBubble);

        final finger = await TimedPointer.create(tester);
        await finger.down(point);
        await tester.pump(const Duration(milliseconds: 50));
        await finger.up();
        await tester.pump(delay);
        final mouse = await TimedPointer.create(
          tester,
          kind: PointerDeviceKind.mouse,
        );
        await mouse.hover(point);

        // It stays away for as long as that hover is left where it is.
        await pumpFrames(
          tester,
          const Duration(milliseconds: 1500),
          expectNoHoverToolbar,
        );
      },
    );
  }

  testWidgets('a mouse that moves within the bubble after a touch tap shows '
      'the toolbar until it leaves', (tester) async {
    await pumpTile(
      tester,
      message: peerMessage(),
      onReplyPressed: (_) {},
    );
    final bubble = tester.getRect(anyBubble);
    final touchPoint = bubble.centerLeft + const Offset(24, 0);
    final mousePoint = bubble.centerRight - const Offset(24, 0);
    expect((mousePoint - touchPoint).dx, greaterThan(60));

    final finger = await TimedPointer.create(tester);
    await finger.down(touchPoint);
    await tester.pump(const Duration(milliseconds: 50));
    await finger.up();
    final mouse = await TimedPointer.create(
      tester,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.hover(touchPoint);
    await tester.pump();
    expectNoHoverToolbar();

    await tester.pump(const Duration(seconds: 1));
    expectNoHoverToolbar();
    await mouse.hover(mousePoint);
    await tester.pumpAndSettle();
    expectHoverToolbar();

    await mouse.hover(const Offset(2, 2));
    await tester.pumpAndSettle();
    expectNoHoverToolbar();
  });

  testWidgets('a stylus never shows the toolbar and still long-presses for '
      'actions', (tester) async {
    var actionsCount = 0;
    await pumpTile(
      tester,
      message: peerMessage(),
      onReplyPressed: (_) {},
      onActionsPressed: (_) => actionsCount++,
    );
    final point = tester.getCenter(anyBubble);
    final stylus = await TimedPointer.create(
      tester,
      kind: PointerDeviceKind.stylus,
    );

    await stylus.hover(point);
    await tester.pumpAndSettle();
    expectNoHoverToolbar();

    await stylus.down(point);
    await tester.pump(const Duration(milliseconds: 50));
    expectNoHoverToolbar();
    await stylus.up();
    await tester.pumpAndSettle();
    expectNoHoverToolbar();

    await stylus.hover(point + const Offset(10, 0));
    await tester.pumpAndSettle();
    expectNoHoverToolbar();

    await stylus.down(point);
    await pumpFrames(
      tester,
      const Duration(milliseconds: 560),
      expectNoHoverToolbar,
    );
    await stylus.up();
    await tester.pumpAndSettle();
    expect(actionsCount, 1);
    expectNoHoverToolbar();
  });

  group('hover toolbar buttons', () {
    final l10n = lookupL10n(const Locale('en'));
    final reply = find.byTooltip(l10n.beaconRoomActionReply);
    final reaction = find.byTooltip(l10n.beaconRoomReactionAddTooltip);
    final overflow = find.byIcon(Icons.more_vert);

    testWidgets(
      'on desktop one toolbar holds reply, reaction and overflow, and the '
      'overflow opens the actions of that message once',
      (tester) async {
        final opened = <String>[];
        await pumpTile(
          tester,
          message: peerMessage(),
          onReplyPressed: (_) {},
          onActionsPressed: (m) => opened.add(m.id),
          size: const Size(1440, 900),
        );
        expect(overflow, findsNothing);
        expect(
          find.byTooltip(l10n.roomMessageActionsFor('Other')),
          findsNothing,
        );

        await hoverBubble(tester);

        expect(reply, findsOneWidget);
        expect(reaction, findsOneWidget);
        expect(overflow, findsOneWidget);
        expect(
          find.byTooltip(l10n.roomMessageActionsFor('Other')),
          findsOneWidget,
        );
        expect(
          tester.getCenter(overflow).dy,
          closeTo(tester.getCenter(reply).dy, 1),
          reason: 'the overflow sits in the same strip as reply',
        );
        await tester.tap(overflow);
        await tester.pumpAndSettle();
        expect(opened, ['m1']);
      },
      variant: const TargetPlatformVariant({TargetPlatform.macOS}),
    );

    for (final (name, withReply, withReaction, withActions) in [
      ('only actions', false, false, true),
      ('only reply', true, false, false),
      ('only reaction', false, true, false),
    ]) {
      testWidgets(
        'with $name available the toolbar shows just that button',
        (tester) async {
          await pumpTile(
            tester,
            message: peerMessage(),
            onReplyPressed: withReply ? (_) {} : null,
            withReaction: withReaction,
            withActions: withActions,
          );
          expect(overflow, findsNothing);

          await hoverBubble(tester);

          expect(reply, withReply ? findsOneWidget : findsNothing);
          expect(reaction, withReaction ? findsOneWidget : findsNothing);
          expect(overflow, withActions ? findsOneWidget : findsNothing);
        },
        variant: const TargetPlatformVariant({TargetPlatform.macOS}),
      );
    }

    testWidgets(
      'a message still being sent offers reaction and overflow but no reply',
      (tester) async {
        await pumpTile(
          tester,
          message: RoomMessage(
            id: 'local:pending',
            beaconId: 'b1',
            authorId: viewer.id,
            author: viewer,
            body: 'Sending…',
            createdAt: createdAt,
          ),
          onReplyPressed: (_) {},
        );
        expect(overflow, findsNothing);

        await hoverBubble(tester);

        expect(reply, findsNothing);
        expect(reaction, findsOneWidget);
        expect(overflow, findsOneWidget);
      },
      variant: const TargetPlatformVariant({TargetPlatform.macOS}),
    );
  });
}
