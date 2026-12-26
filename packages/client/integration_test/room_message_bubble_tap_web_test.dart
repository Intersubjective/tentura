// tentura-c6xuz on the real web engine. With the semantics tree on (every dev
// build, and any screen reader) the engine can answer a click with the tap
// action of the semantics node under it instead of the pointer events. The
// bubble's own node has such an action (its actions entry), so only a browser
// shows that a finger does not trigger it.
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';

import '../test/features/beacon_threads/support/bubble_tap_harness.dart';
import '../test/support/message_actions_semantics.dart';

/// A finger's tap as Chrome reports it, on whatever DOM element is there.
Future<void> _fingerTap(WidgetTester tester, Offset point) async {
  final binding = tester.binding;
  final view = web.document.querySelector('flutter-view')!;
  final bounds = view.getBoundingClientRect();
  final x = (point.dx + bounds.left).round();
  final y = (point.dy + bounds.top).round();
  final target = web.document.elementFromPoint(x, y)!;
  final previous = binding.shouldPropagateDevicePointerEvents;
  binding.shouldPropagateDevicePointerEvents = true;
  try {
    for (final type in ['pointerdown', 'pointerup', 'click']) {
      target.dispatchEvent(
        web.PointerEvent(
          type,
          web.PointerEventInit(
            bubbles: true,
            cancelable: true,
            composed: true,
            clientX: x,
            clientY: y,
            buttons: type == 'pointerdown' ? 1 : 0,
            pointerId: 7,
            pointerType: 'touch',
            isPrimary: true,
          ),
        ),
      );
    }
    // Past the engine's click debounce and the double-tap window.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  } finally {
    binding.shouldPropagateDevicePointerEvents = previous;
  }
}

/// The strip between the bubble's edge and its text, which belongs to no text
/// node: there the finger is on the bubble's own semantics node.
Offset _bubblePadding(WidgetTester tester) {
  final bubble = tester.getRect(
    find.byKey(TestIds.key(TestIds.roomMessageBubblePressScale)),
  );
  return bubble.centerLeft + const Offset(4, 0);
}

/// Clicks a semantics node as a screen reader does: no pointer events.
Future<void> _assistiveClick(
  WidgetTester tester,
  FinderBase<SemanticsNode> node,
) async {
  expect(node, findsOne);
  final id = 'flt-semantic-node-${node.evaluate().single.id}';
  (web.document.getElementById(id)! as web.HTMLElement).click();
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final l10n = L10nEn();
  const touch = TargetPlatformVariant({TargetPlatform.android});

  Future<void> withSemantics(
    WidgetTester tester,
    Future<void> Function() body,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await body();
    } finally {
      handle.dispose();
    }
  }

  testWidgets(
    'a finger tap on a text bubble opens nothing; the entry for screen '
    'readers opens the actions',
    (tester) => withSemantics(tester, () async {
      final log = await pumpTapTile(tester, tapTextMessage());

      await _fingerTap(tester, tester.getCenter(tapText));
      expect(log.actions, isEmpty);
      await _fingerTap(tester, _bubblePadding(tester));
      expect(log.actions, isEmpty);

      await _assistiveClick(
        tester,
        messageActionsSemantics(l10n.roomMessageActionsFor('Ann')),
      );
      expect(log.actions, ['plain']);
    }),
    variant: touch,
  );

  testWidgets(
    'a finger tap on a message with a linked item opens the item',
    (tester) => withSemantics(tester, () async {
      final log = await pumpTapTile(tester, tapLinkedMessage());

      await _fingerTap(tester, tester.getCenter(tapText));
      expect(log.items, ['item1']);
      await _fingerTap(tester, _bubblePadding(tester));
      expect(log.items, ['item1', 'item1']);
      expect(log.actions, isEmpty);
    }),
    variant: touch,
  );

  testWidgets(
    'finger taps in a poll choose a value and submit it',
    (tester) => withSemantics(tester, () async {
      final log = await pumpTapTile(tester, tapPollMessage(PollType.multiple));

      await _fingerTap(
        tester,
        tester.getCenter(find.text('Which day works?').last),
      );
      await _fingerTap(
        tester,
        tester.getCenter(find.text(l10n.beaconRoomPollSubmit)),
      );
      expect(log.votes, isEmpty);
      await _fingerTap(tester, tester.getCenter(find.text('Saturday')));
      await _fingerTap(
        tester,
        tester.getCenter(find.text(l10n.beaconRoomPollSubmit)),
      );
      expect(log.votes.single.variants, ['Saturday']);
      expect(log.actions, isEmpty);
    }),
    variant: touch,
  );
}
