import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_lobby/ui/bloc/beacon_lobby_entry_cubit.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';

import '../beacon_lobby/fake_lobby_port.dart';
import '../beacon_threads/room_cubit_fakes.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';
import 'questions_chat_support.dart';

/// #526 (D1): someone the Request was sent to asks the author **before**
/// offering help, so the way into Questions must be on the page they see —
/// the showcase — as a card on a phone and as the leading chat pane on a wide
/// screen, gated by the server's `BeaconLobbyAccess` probe (shown only when it
/// answers canRead).
void main() {
  const recipient = 'recipient';

  tearDown(() async {
    await unregisterBeaconViewHarnessGetIt();
    if (GetIt.I.isRegistered<BeaconLobbyCase>()) {
      await GetIt.I.unregister<BeaconLobbyCase>();
    }
  });

  Future<FakeLobbyPort> pumpShowcase(
    WidgetTester tester, {
    required Size size,
    required bool inAudience,
    FakeBeaconThreadsRepository? roomRepo,
  }) async {
    final port = FakeLobbyPort(
      viewerId: recipient,
      authorId: kBeaconViewHarnessAuthorId,
      // The fake's stand-in for the server audience: someone the Request
      // was sent to (no help offer needed).
      offerers: {if (inAudience) recipient},
    );
    if (GetIt.I.isRegistered<BeaconLobbyCase>()) {
      await GetIt.I.unregister<BeaconLobbyCase>();
    }
    GetIt.I.registerSingleton<BeaconLobbyCase>(
      lobbyCaseFor(port, FakeRealtimeSyncPort()),
    );
    final author = beaconViewHarnessAuthorState();
    await pumpBeaconViewHarness(
      tester,
      size: size,
      beaconState: author.copyWith(
        beacon: author.beacon.copyWith(
          description: 'Help us move on Saturday.',
          images: const [ImageEntity(id: 'cover')],
          accessLevel: BeaconAccessLevel.observer,
          viewerCanForward: true,
        ),
        myProfile: const Profile(id: recipient, displayName: 'Theo'),
        roomParticipants: const [],
      ),
      threadsState: beaconViewHarnessThreadsState(),
      roomRepo: roomRepo,
      afterGetItRegistered: registerQuestionsChat,
    );
    await pumpBesideChat(tester);
    return port;
  }

  testWidgets('phone: a recipient who has not offered help sees Questions '
      'on the showcase', (tester) async {
    final port = await pumpShowcase(
      tester,
      size: kBeaconViewHarnessCompact,
      inAudience: true,
    );
    expect(find.byType(BeaconLobbyChat), findsNothing);
    expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
    final entry = find.byKey(BeaconLobbyEntryRow.entryKey);
    expect(entry, findsOneWidget);
    expect(
      find.descendant(of: entry, matching: find.text('Questions')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: entry,
        matching: find.textContaining('Ask the author before offering help'),
      ),
      findsOneWidget,
    );
    expect(port.calls, contains('access'));
    // Probing never opens (creates) the Questions scope.
    expect(port.calls, isNot(contains('open')));
  });

  testWidgets('desktop: Questions is the leading chat pane beside the '
      'showcase, wider than it, and the card is gone', (tester) async {
    final port = await pumpShowcase(
      tester,
      size: const Size(1440, 900),
      inAudience: true,
      roomRepo: FakeBeaconThreadsRepository(userId: recipient)
        ..messages = [
          RoomMessage(
            id: 'M1',
            beaconId: 'B1',
            authorId: kBeaconViewHarnessAuthorId,
            author: const Profile(
              id: kBeaconViewHarnessAuthorId,
              displayName: 'Ada',
            ),
            body: 'Bring gloves and a trolley if you have one. ' * 8,
            createdAt: DateTime.utc(2026, 10, 1, 12),
            threadItemId: 'Llobby',
          ),
        ],
    );
    expect(port.calls, contains('open'));
    final chat = find.byType(BeaconLobbyChat);
    expect(chat, findsOneWidget);
    expect(find.byKey(BeaconLobbyEntryRow.entryKey), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(beaconSplitChatHeaderKey),
        matching: find.text('Questions'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: chat,
        matching: find.byKey(TestIds.key(TestIds.roomMessageInput)),
      ),
      findsOneWidget,
    );
    final details = find.byType(PaneScaffoldMessenger);
    expect(
      find.descendant(
        of: details,
        matching: find.byType(BeaconShowcaseSurface),
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(chat).width,
      greaterThan(tester.getSize(details).width),
    );
    expect(tester.getSize(details).width, greaterThanOrEqualTo(440));
    // The top bar over both panes names the Request; its photo waits below the
    // gist.
    expectToolbarNamesRequest(beaconViewHarnessAuthorState().beacon.title);
    expect(
      inside(find.byType(TenturaTopBar), find.byIcon(Icons.more_vert)),
      findsOneWidget,
    );
    final photo = find.byType(BeaconImageGallery);
    expect(photo, findsOneWidget);
    expect(
      tester.getTopLeft(photo).dy,
      greaterThan(
        tester.getBottomLeft(find.text('Help us move on Saturday.')).dy,
      ),
    );
    expect(
      tester.getSize(find.byType(RoomMessageTextBody).first).width,
      lessThanOrEqualTo(TenturaSpacing.chatBubbleMaxWidth),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop: an own act on the page re-reads the pane, and losing '
      'the access closes it', (tester) async {
    final port = await pumpShowcase(
      tester,
      size: const Size(1440, 900),
      inAudience: true,
    );
    final entry = tester
        .element(find.byType(BeaconLobbyChat))
        .read<BeaconLobbyEntryCubit>();
    port
      ..canPost = false
      ..limitReason = BeaconLobbyLimitReason.cantHelp;
    await entry.load();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      find.descendant(
        of: find.byType(BeaconLobbyChat),
        matching: find.byKey(TestIds.key(TestIds.roomMessageInput)),
      ),
      findsNothing,
    );
    port.offerers.clear();
    await entry.load();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(BeaconLobbyChat), findsNothing);
    expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (name, size) in [
    ('phone', kBeaconViewHarnessCompact),
    ('desktop', kBeaconViewHarnessExpanded),
  ]) {
    testWidgets('$name: a viewer the probe says cannot read gets no '
        'Questions entry', (
      tester,
    ) async {
      final port = await pumpShowcase(tester, size: size, inAudience: false);
      expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
      expect(find.byKey(BeaconLobbyEntryRow.entryKey), findsNothing);
      expect(find.byType(BeaconLobbyChat), findsNothing);
      expect(port.calls, contains('access'));
      final title = beaconViewHarnessAuthorState().beacon.title;
      if (name == 'desktop') {
        expectToolbarNamesRequest(title);
      } else {
        expect(inside(requestDetailHeader, find.text(title)), findsOneWidget);
      }
    });
  }
}
