import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../features/beacon_threads/support/room_send_harness.dart';
import '../../support/phone_surface.dart';

const _complexTail =
    'e\u0301🇺🇦👨‍👩‍👧‍👦'; // Three clusters, not three code units.
final _limit = '${'x' * 3997}$_complexTail';

void main() {
  const hosts = {
    'Request Discussion': RoomCapabilities.request(),
    'Questions': RoomCapabilities.questions(),
    'Post replies': RoomCapabilities.post(),
  };

  Future<void> mount(WidgetTester tester, RoomCapabilities capabilities) async {
    await usePhoneSurface(tester);
    final session = RoomSendHarness(RecordingRoomSendRepository());
    await session.register();
    final room = session.newRoom(
      capabilities: capabilities,
      threadItemId: capabilities.isQuestions ? 'questions-1' : null,
      lobbyAccess: capabilities.isQuestions
          ? const BeaconLobbyAccess(canRead: true, canPost: true)
          : null,
    );
    addTearDown(room.close);
    await session.mount(tester, room);
  }

  for (final MapEntry(key: host, value: capabilities) in hosts.entries) {
    testWidgets(
      '$host uses the shared composer and counts from 3200 clusters',
      (
        tester,
      ) async {
        await mount(tester, capabilities);
        expect(find.byType(BeaconRoomComposer), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);
        expect(sendComposerField, findsOneWidget);

        final below = '${'x' * 3196}$_complexTail';
        await tester.enterText(sendComposerField, '  $below  ');
        await tester.pump();
        expect(sendComposerText(tester), '  $below  ');
        expect(find.textContaining('/4000'), findsNothing);

        await tester.enterText(sendComposerField, '  ${below}x  ');
        await tester.pump();
        expect(sendComposerText(tester), '  ${below}x  ');
        expect(inSendComposer(find.text('3200/4000')), findsOneWidget);
      },
    );

    const extras = {
      'flag': '🇺🇦',
      'joined emoji': '👨‍👩‍👧‍👦',
      'accented letter': 'e\u0301',
    };
    for (final MapEntry(key: label, value: cluster) in extras.entries) {
      testWidgets(
        '$host caps committed input without splitting an extra $label',
        (
          tester,
        ) async {
          await mount(tester, capabilities);
          await tester.enterText(sendComposerField, '$_limit$cluster');
          await tester.pump();

          // The entire 4,000-cluster prefix, including all three complex endings,
          // must survive; checking only a length could miss a damaged sequence.
          expect(sendComposerText(tester), _limit);
          expect(inSendComposer(find.text('4000/4000')), findsOneWidget);
        },
      );
    }

    testWidgets('$host leaves an over-limit IME edit alone until commit', (
      tester,
    ) async {
      await mount(tester, capabilities);
      await tester.enterText(sendComposerField, _limit);
      const finalCluster = 'e\u0301';
      final composingText = '$_limit$finalCluster';
      final composing = TextEditingValue(
        text: composingText,
        selection: TextSelection.collapsed(offset: composingText.length),
        composing: TextRange(start: _limit.length, end: composingText.length),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pump();
      expect(
        tester.widget<TextField>(sendComposerField).controller!.value,
        composing,
      );

      tester.testTextInput.updateEditingValue(
        composing.copyWith(composing: TextRange.empty),
      );
      await tester.pump();
      expect(sendComposerText(tester), _limit);
      expect(inSendComposer(find.text('4000/4000')), findsOneWidget);
    });
  }
}
