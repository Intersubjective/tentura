import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/thread_detail.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../beacon_threads/room_cubit_fakes.dart';
import '../beacon_threads/support/room_body_harness.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';

const _desktop = Size(1440, 900);
const _author = Profile(id: kBeaconViewHarnessAuthorId, displayName: 'Author');

class _WithChildRequests extends Cubit<BeaconHierarchyState>
    implements BeaconHierarchyCubit {
  _WithChildRequests()
    : super(
        BeaconHierarchyState(
          capabilities: const BeaconHierarchyCapabilities(
            canListChildren: true,
            canCreateChild: false,
          ),
          active: BeaconHierarchyGroupSlice(
            items: [
              for (var i = 0; i < 22; i++)
                BeaconHierarchySummary(
                  beaconId: 'child-$i',
                  title: 'Collect supplies for station $i',
                  status: BeaconStatus.open,
                  publishedAt: kBeaconViewHarnessNow,
                  isTombstone: false,
                ),
            ],
          ),
        ),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _withRequest(
  WidgetTester tester,
  Future<void> Function() check, {
  required List<String> messages,
  BeaconHierarchyCubit? hierarchy,
  Coordinates? place,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _desktop;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final roomRepo = FakeBeaconThreadsRepository(userId: _author.id)
    ..messages = [
      for (final (index, body) in messages.indexed)
        RoomMessage(
          id: 'm-$index',
          beaconId: kBeaconViewHarnessBeaconId,
          authorId: _author.id,
          author: _author,
          body: body,
          createdAt: kBeaconViewHarnessNow.add(Duration(minutes: index)),
        ),
    ];
  final host = ThreadHostCubit(
    beaconId: kBeaconViewHarnessBeaconId,
    roomCubitFactory:
        ({
          required beaconId,
          threadItemId,
          initialUnreadAnchorAt,
          capabilities = const RoomCapabilities.request(),
        }) => RoomCubit(
          beaconId: beaconId,
          threadItemId: threadItemId,
          initialUnreadAnchorAt: initialUnreadAnchorAt,
          capabilities: capabilities,
          beaconRoomCase: roomCubitMakeCase(roomRepo),
          coordinationItemRoomSync: CoordinationItemRoomSync(),
          presenceRepository: roomCubitFakePresenceRepository(),
        ),
  );
  final author = beaconViewHarnessAuthorState();
  try {
    await pumpBeaconViewHarness(
      tester,
      size: _desktop,
      beaconState: author.copyWith(
        beacon: author.beacon.copyWith(coordinates: place),
      ),
      threadsState: beaconViewHarnessThreadsState(),
      host: host,
      hierarchyCubit: hierarchy,
      viewTab: 'now',
    );
    await tester.pumpAndSettle();
    expect(host.roomCubit?.state.messages, hasLength(messages.length));
    expect(find.byType(RoomMessageTile), findsWidgets);
    await pumpUntilViewportDone(tester);
    await tester.pumpAndSettle();
    await check();
  } finally {
    // Detach the room before closing its subscriptions, while the widget
    // test clock can still drain futures. addTearDown runs too late for this.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final closing = host.close();
    await tester.pump();
    await closing;
  }
}

/// The same gestures and keyboard walk run on the widget binding and in Chrome.
void requestDesktopSplitScrollScenario() {
  testWidgets(
    'scrolling either desktop pane preserves the other reading position',
    (
      tester,
    ) async {
      final hierarchy = _WithChildRequests();
      addTearDown(hierarchy.close);
      await _withRequest(
        tester,
        () async {
          final overview = find.byType(BeaconNowSurface);
          final detailScroll = inside(overview, find.byType(Scrollable)).first;
          final thread = find.byType(ThreadDetail);
          final messageList = inside(thread, find.byType(ListView));
          final messageScroll = inside(messageList, find.byType(Scrollable));
          final detail = tester.state<ScrollableState>(detailScroll).position;
          final chat = tester.state<ScrollableState>(messageScroll).position;
          expect(detail.maxScrollExtent, greaterThan(300));
          expect(chat.maxScrollExtent, greaterThan(300));

          final chatStart = chat.pixels;
          final detailStart = detail.pixels;
          await tester.drag(overview, const Offset(0, -300));
          await tester.pumpAndSettle();
          expect(detail.pixels, greaterThan(detailStart));
          expect(chat.pixels, closeTo(chatStart, 0.01));

          final detailAfterDrag = detail.pixels;
          // The discussion can open at its latest messages or an unread anchor.
          // Drag toward the side with room left to scroll in either case.
          final chatDelta = chatStart > chat.maxScrollExtent / 2
              ? 300.0
              : -300.0;
          await tester.drag(messageList, Offset(0, chatDelta));
          await tester.pumpAndSettle();
          expect((chat.pixels - chatStart).abs(), greaterThan(0));
          expect(detail.pixels, closeTo(detailAfterDrag, 0.01));
          expect(tester.takeException(), isNull);

          // Confirm these interactions were available in the new split, not merely
          // the old two-scrollbar layout with a chat that occupied most of the body.
          expect(
            tester.getSize(find.byType(BeaconRoomSurface)).width,
            closeTo(540.4, 0.5),
          );
        },
        hierarchy: hierarchy,
        messages: [
          for (var i = 0; i < 35; i++) 'Supply update from station $i',
        ],
      );
    },
  );
}

void requestDesktopSplitFocusScenario() {
  testWidgets(
    'Tab visits messages and composer, then the detail header before Overview',
    (
      tester,
    ) async {
      await _withRequest(
        tester,
        () async {
          final tiles = find.byType(RoomMessageTile);
          expect(tiles, findsNWidgets(2));
          final messages = tiles.evaluate().toList();
          final detail = tester.element(find.byType(PaneScaffoldMessenger));
          final header = tester.element(requestDetailHeader);
          final overview = tester.element(find.byType(BeaconNowSurface));
          final input = find.byKey(TestIds.key(TestIds.roomMessageInput));
          final composer = tester
              .widget<EditableText>(inside(input, find.byType(EditableText)))
              .focusNode;
          final composerRect = tester.getRect(input);
          final discussion = tester.element(find.byType(BeaconRoomSurface));
          final menu = tester.element(
            find.byKey(TestIds.key(TestIds.beaconOverflowMenu)),
          );
          final skip = Focus.of(tester.element(find.text('Skip to content')))
            ..requestFocus();
          await tester.pumpAndSettle();

          bool isIn(FocusNode focus, Element region) {
            final context = focus.context;
            if (identical(context, region)) return true;
            var found = false;
            context?.visitAncestorElements((element) {
              found = identical(element, region);
              return !found;
            });
            return found;
          }

          final stops = <String>[];
          var looped = false;
          for (var i = 0; i < 80; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
            final focus = FocusManager.instance.primaryFocus!;
            if (identical(focus, skip)) {
              looped = true;
              break;
            }
            final message = messages.indexWhere((tile) => isIn(focus, tile));
            stops.add(switch ((identical(focus, composer), message)) {
              (true, _) => 'composer',
              (false, >= 0) => 'message $message',
              _ when isIn(focus, menu) =>
                isIn(focus, detail) ? 'detail menu' : 'toolbar menu',
              _ when isIn(focus, header) && isIn(focus, detail) =>
                'detail header',
              _ when isIn(focus, overview) && isIn(focus, detail) =>
                'detail Overview',
              _ when isIn(focus, detail) => 'detail other',
              _ when isIn(focus, discussion) =>
                focus.rect.center.dy >= composerRect.top
                    ? 'composer action'
                    : 'discussion',
              _ => 'other',
            });
          }
          expect(looped, isTrue, reason: 'Tab returns to the start: $stops');
          final composerAt = stops.indexOf('composer');
          final firstDetail = stops.indexWhere(
            (stop) => stop.startsWith('detail'),
          );
          final lastComposer = stops.lastIndexWhere(
            (stop) => stop.startsWith('composer'),
          );
          expect(
            composerAt,
            greaterThan(0),
            reason: 'Composer is reachable: $stops',
          );
          expect(
            firstDetail,
            lastComposer + 1,
            reason: 'Detail starts after the composer and its controls: $stops',
          );
          expect(
            stops.take(composerAt).where((stop) => stop.startsWith('message')),
            ['message 0', 'message 1'],
          );
          expect(
            stops
                .skip(firstDetail)
                .where(
                  (stop) => stop == 'discussion' || stop.startsWith('message'),
                ),
            isEmpty,
            reason: 'Discussion stops are not revisited after detail: $stops',
          );
          expect(
            stops,
            contains('detail menu'),
            reason: 'The overflow is also a detail focus stop: $stops',
          );
          expect(stops, isNot(contains('toolbar menu')));
          final headerAt = stops.indexOf('detail header');
          final overviewAt = stops.indexOf('detail Overview');
          expect(
            headerAt,
            greaterThanOrEqualTo(firstDetail),
            reason:
                'Tab must reach a control inside BeaconDetailHeader: $stops',
          );
          expect(
            overviewAt,
            greaterThan(headerAt),
            reason: 'The header is visited before Overview content: $stops',
          );
          expect(
            stops[firstDetail],
            anyOf('detail header', 'detail menu'),
            reason:
                'Detail starts with its heading controls, not Overview: $stops',
          );
        },
        messages: ['The ladder is in the garage', 'I can bring it on Saturday'],
        // A real interactive header control, so the test need not require the
        // static Request title to become an extra Tab stop.
        place: const Coordinates(lat: 55.75, long: 37.62),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
