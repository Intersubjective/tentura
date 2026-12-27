// What the server answers to a removal decides what the viewer is offered, and
// what each offer asks of the server: from the response to the screen and back.

import 'package:flutter_test/flutter_test.dart';

import '../../support/forward_removal_contract.dart';
import '../../support/quiet_forwards_contract.dart';
import 'activity_forward_removal_support.dart';

const _reply = (
  id: 'Nreply',
  kind: 'roomActivityLowPriority',
  type: 'roomMessagePosted',
  text: 'Count me in',
);

typedef _Placement = ({
  String name,
  String path,
  ForwardedItem Function({
    List<Forwarder> preview,
    int? distinctSenders,
    List<Forwarder>? forwarders,
  })
  item,
});

final _placements = <_Placement>[
  (
    name: 'pinned Request',
    path: activityPath,
    item:
        ({
          preview = const [alexForwards],
          distinctSenders,
          forwarders,
        }) => ForwardedItem(
          'Brequest00001',
          'Fix the garden fence',
          preview: preview,
          distinctSenders: distinctSenders,
          forwarders: forwarders,
        ),
  ),
  (
    name: 'watched Request',
    path: watchingPath,
    item:
        ({
          preview = const [alexForwards],
          distinctSenders,
          forwarders,
        }) => ForwardedItem(
          'Bwatched00001',
          'Carry the piano upstairs',
          status: statusWatching,
          preview: preview,
          distinctSenders: distinctSenders,
          forwarders: forwarders,
        ),
  ),
  (
    name: 'forwarded Post',
    path: activityPath,
    item:
        ({
          preview = const [alexForwards],
          distinctSenders,
          forwarders,
        }) => ForwardedItem(
          'Bpost00000001',
          'Lanterns by the river tonight',
          isPost: true,
          preview: preview,
          distinctSenders: distinctSenders,
          forwarders: forwarders,
        ),
  ),
];

void main() {
  for (final placement in _placements) {
    group('After a ${placement.name} is removed', () {
      late ForwardedItem item;

      forwardsTest(
        '«Not for me» adds to that removal, and Undo takes both back',
        path: placement.path,
        items: () => [item = placement.item()],
        body: (viewer) async {
          await viewer.removeOnly();
          await viewer.press(viewer.inBar('Not for me'));

          expect(viewer.server.asked(RemovalWire.notForMe), [
            {RemovalWire.upgrade.argument: 'Dremoval1'},
          ]);
          viewer.expectGone(item);

          await viewer.press(viewer.inBar('Undo'));

          expect(viewer.server.asked(RemovalWire.undo), [
            {RemovalWire.undo.argument: 'Dremoval1'},
          ]);
          expect(viewer.server.asked(RemovalWire.remove), hasLength(1));
          viewer.expectShown(item);
        },
      );

      forwardsTest(
        'the only person who forwarded it can be quieted, by the name in the '
        'answer',
        path: placement.path,
        items: () => [
          item = placement.item(
            preview: const [alexForwards, sofiaForwards],
            forwarders: const [sofiaForwards],
          ),
        ],
        body: (viewer) async {
          await viewer.removeOnly();

          expect(viewer.inBar('Less from Sofia'), findsOneWidget);
          expect(find.text('Less from Alex'), findsNothing);
          expect(viewer.inBar('Undo'), findsOneWidget);
        },
      );

      for (final (who, forwarders) in [
        ('two people forwarded it', const [alexForwards, sofiaForwards]),
        ('the server names nobody', const <Forwarder>[]),
      ]) {
        forwardsTest(
          'nobody can be quieted when $who, though its card named one person',
          path: placement.path,
          items: () => [item = placement.item(forwarders: forwarders)],
          body: (viewer) async {
            await viewer.removeOnly();

            expect(find.textContaining('Less from'), findsNothing);
            expect(viewer.inBar('Undo'), findsOneWidget);
          },
        );
      }

      forwardsTest(
        '«Less from Alex» quiets Alex, and its Undo takes back only that',
        path: placement.path,
        items: () => [item = placement.item()],
        body: (viewer) async {
          await viewer.removeOnly();
          await viewer.press(viewer.inBar('Less from Alex'));

          expect(viewer.server.askedQuiet(QuietWire.quietManually), [
            {QuietWire.quietManually.argument: alexForwards.id},
          ]);
          viewer
            ..expectGone(item)
            ..expectNoRemovalActions();

          await viewer.press(viewer.inBar('Undo'));

          expect(viewer.server.askedQuiet(QuietWire.undoManual), [
            {QuietWire.undoManual.argument: 'Cquiet0000001'},
          ]);
          expect(viewer.server.asked(RemovalWire.undo), isEmpty);
          expect(viewer.server.askedQuiet(QuietWire.showAsUsual), isEmpty);
          viewer.expectGone(item, reason: 'the removal itself still stands');
        },
      );
    });
  }

  late ForwardedItem item;

  forwardsTest(
    'Quieting somebody who was quiet already is confirmed without an Undo',
    items: () => [item = _placements.first.item()],
    body: (viewer) async {
      viewer.server.quietChange = null;
      await viewer.removeOnly();

      await viewer.press(viewer.inBar('Less from Alex'));

      expect(
        viewer.server.askedQuiet(QuietWire.quietManually),
        hasLength(1),
      );
      expect(
        find.textContaining('Alex').hitTestable(),
        findsOneWidget,
        reason: 'the confirmation',
      );
      expect(find.text('Undo'), findsNothing);
      viewer.expectGone(item);
    },
  );

  group('Reading everything again after a removal', () {
    forwardsTest(
      'keeps the Request away and its live event in the feed',
      items: () => [
        item = _placements.first.item()..events = [_reply],
      ],
      body: (viewer) async {
        await viewer.removeOnly();
        await viewer.reload();

        expect(viewer.remove, findsNothing);
        expect(
          find.textContaining(item.title, findRichText: true),
          findsWidgets,
          reason: 'the live event of the Request is still reachable',
        );
        expect(viewer.server.asked(RemovalWire.remove), hasLength(1));
        expect(
          viewer.server.decisions.map((write) => write.operation),
          isNot(contains('attentionClear')),
        );
      },
    );

    forwardsTest(
      'keeps the Post row for its live event, no longer as a forward',
      items: () => [
        item = _placements.last.item()..events = [_reply],
      ],
      body: (viewer) async {
        await viewer.removeOnly();
        await viewer.reload();

        viewer.expectShown(item);
        expect(
          find.textContaining(_reply.text, findRichText: true),
          findsOneWidget,
          reason: 'the row is now about the reply',
        );
        expect(
          viewer.server.decisions.map((write) => write.operation),
          isNot(contains('attentionClear')),
        );
      },
    );

    for (final placement in _placements) {
      forwardsTest(
        'does not bring back a ${placement.name}',
        path: placement.path,
        items: () => [item = placement.item()],
        body: (viewer) async {
          await viewer.removeOnly();
          await viewer.letMessagesPass();
          await viewer.reload();

          viewer.expectGone(item);
        },
      );
    }
  });
}
