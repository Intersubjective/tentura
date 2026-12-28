// Taking a forwarded Request or Post out of Activity, as the viewer does it:
// one tap, what is offered afterwards, and taking it back.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/inbox/ui/widget/post_attention_row.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/inbox/ui/widget/tombstone_row.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/forward_removal_contract.dart';
import '../../support/quiet_forwards_contract.dart';
import '../../support/statement_app_harness.dart';
import 'activity_forward_removal_support.dart';
import 'activity_quiet_offer_support.dart';

const _russian = Locale('ru');

ForwardedItem _request({String note = '', List<LiveEvent> events = const []}) =>
    ForwardedItem(
      'Brequest00001',
      'Fix the garden fence',
      privateNote: note,
      events: events,
    );

ForwardedItem _otherRequest() =>
    ForwardedItem('Brequest00002', 'Paint the old boat');

ForwardedItem _watched({String note = ''}) => ForwardedItem(
  'Bwatched00001',
  'Carry the piano upstairs',
  status: statusWatching,
  privateNote: note,
);

ForwardedItem _post({
  List<LiveEvent> events = const [],
  bool isOwn = false,
}) => ForwardedItem(
  'Bpost00000001',
  'Lanterns by the river tonight',
  isPost: true,
  isOwn: isOwn,
  events: events,
);

/// Where a forwarded item is shown, and what it is.
final _placements =
    <({String name, String path, ForwardedItem Function() item})>[
      (name: 'pinned Request', path: activityPath, item: _request),
      (name: 'watched Request', path: watchingPath, item: _watched),
      (name: 'forwarded Post', path: activityPath, item: _post),
    ];

void main() {
  for (final placement in _placements) {
    group('A ${placement.name}', () {
      late ForwardedItem item;
      List<ForwardedItem> items() => [item = placement.item()];

      forwardsTest(
        'goes with one tap, before the server has answered',
        path: placement.path,
        items: items,
        body: (viewer) async {
          viewer.expectShown(item);
          final answer = viewer.server.gate = Completer<void>();

          await viewer.press(viewer.remove);

          expect(find.byType(Dialog), findsNothing);
          expect(find.byType(AlertDialog), findsNothing);
          viewer.expectGone(item, reason: 'while the request is on its way');
          expect(find.byType(TombstoneRow), findsNothing);

          answer.complete();
          await viewer.app.settle();
          viewer.expectGone(item);
          expect(find.byType(TombstoneRow), findsNothing);
          expect(viewer.inBar('Not for me'), findsOneWidget);
          expect(viewer.inBar('Less from Alex'), findsOneWidget);
          expect(viewer.inBar('Undo'), findsOneWidget);
        },
      );

      forwardsTest(
        'is removed once by a double tap, and nothing else is written',
        path: placement.path,
        items: items,
        body: (viewer) async {
          await viewer.pressTwice(viewer.remove);

          expect(viewer.server.decisions.map((w) => w.operation), [
            RemovalWire.remove.operation,
          ]);
          expect(viewer.server.asked(RemovalWire.remove), [
            {RemovalWire.remove.argument: item.id},
          ]);
        },
      );

      forwardsTest(
        'comes back to its place with Undo, asked once by a double tap',
        path: placement.path,
        items: items,
        body: (viewer) async {
          await viewer.removeOnly();
          viewer.expectGone(item);

          await viewer.pressTwice(viewer.inBar('Undo'));

          expect(viewer.server.asked(RemovalWire.undo), [
            {RemovalWire.undo.argument: 'Dremoval1'},
          ]);
          viewer.expectShown(item);
          expect(viewer.remove, findsOneWidget);
          expect(viewer.server.asked(RemovalWire.remove), hasLength(1));
        },
      );

      forwardsTest(
        'stays away when something newer has overtaken the removal',
        path: placement.path,
        items: items,
        body: (viewer) async {
          await viewer.removeOnly();
          viewer.server.overtaken = true;

          await viewer.press(viewer.inBar('Undo'));

          expect(
            find.textContaining(viewer.couldNotUndo).hitTestable(),
            findsOneWidget,
          );
          viewer.expectGone(item, reason: 'the server did not put it back');
        },
      );

      forwardsTest(
        'returns with an error when the removal fails, and offers no actions',
        path: placement.path,
        items: items,
        body: (viewer) async {
          viewer.server.refused.add(RemovalWire.remove.operation);

          await viewer.press(viewer.remove);

          expect(viewer.server.asked(RemovalWire.remove), hasLength(1));
          viewer.expectShown(item);
          expect(find.byType(SnackBar), findsOneWidget, reason: 'an error');
          viewer.expectNoRemovalActions();
          expect(viewer.inBar('Undo'), findsNothing);
        },
      );

      forwardsTest(
        'offers all three actions in Russian on a small phone with large text',
        path: placement.path,
        locale: _russian,
        size: smallPhone,
        textScale: 1.3,
        items: items,
        body: (viewer) async {
          if (!item.isPost) {
            expect(
              find.bySemanticsLabel(RegExp('Убрать из активности')),
              findsWidgets,
            );
          }
          await viewer.press(viewer.remove);

          for (final action in ['Не для меня', 'Реже от Alex', 'Отменить']) {
            expect(viewer.inBar(action), findsOneWidget, reason: action);
            final box = viewer.tester.getRect(viewer.inBar(action));
            expect(box.left, greaterThanOrEqualTo(0), reason: action);
            expect(box.right, lessThanOrEqualTo(375), reason: action);
            expect(box.bottom, lessThanOrEqualTo(667), reason: action);
            expect(
              viewer.tester.getSemantics(viewer.inBar(action)),
              isSemantics(label: action, isButton: true, hasTapAction: true),
              reason: action,
            );
          }
          expect(viewer.tester.takeException(), isNull);
        },
      );
    });
  }

  group('The state the server has', () {
    late ForwardedItem item;

    forwardsTest(
      'is shown after a refused Undo, though nobody announced the change',
      items: () => [item = _request()],
      body: (viewer) async {
        await viewer.removeOnly();
        viewer.server.overtaken = true;
        // Forwarded anew meanwhile; the hint about it was lost.
        item.status = statusWaiting;

        await viewer.press(viewer.inBar('Undo'));

        expect(
          find.textContaining(viewer.couldNotUndo).hitTestable(),
          findsOneWidget,
        );
        viewer.expectShown(item);
      },
    );

    forwardsTest(
      'is explained in Russian when Undo is refused',
      locale: _russian,
      items: () => [_request()],
      body: (viewer) async {
        await viewer.press(viewer.remove);
        viewer.server.overtaken = true;

        await viewer.press(viewer.inBar('Отменить'));

        expect(
          find.textContaining('Не удалось отменить').hitTestable(),
          findsOneWidget,
        );
      },
    );
  });

  group('A Post row about something other than its arrival', () {
    const events = <String, LiveEvent>{
      'a reply': (
        id: 'Nreply',
        kind: 'roomActivityLowPriority',
        type: 'roomMessagePosted',
        text: 'Count me in',
      ),
      "replies to the viewer's own Post": (
        id: 'Nown',
        kind: 'roomActivityLowPriority',
        type: 'roomMessagePosted',
        text: 'Me too',
      ),
      'a mention': (
        id: 'Nmention',
        kind: 'roomMention',
        type: 'roomMessagePosted',
        text: 'What do you think?',
      ),
      'the first responses': (
        id: 'Nfirst',
        kind: 'postFirstResponse',
        type: 'postFirstResponse',
        text: 'First answers',
      ),
      'its end': (
        id: 'Nexpiry',
        kind: 'postExpiringSoon',
        type: 'postExpiringSoon',
        text: 'Ends soon',
      ),
    };
    for (final MapEntry(key: name, value: event) in events.entries) {
      late ForwardedItem post;
      forwardsTest(
        'only clears its events when closed: $name',
        items: () => [
          post = _post(events: [event], isOwn: event.id == 'Nown')
            ..arrived = false,
        ],
        body: (viewer) async {
          viewer.expectShown(post);

          await viewer.press(find.byKey(PostAttentionRow.dismissKey));

          expect(viewer.server.asked(RemovalWire.remove), isEmpty);
          expect(
            viewer.server.decisions.map((write) => write.operation),
            contains('attentionClear'),
          );
          viewer
            ..expectGone(post)
            ..expectNoRemovalActions();
        },
      );
    }
  });

  group('Undo among other forwards', () {
    late ForwardedItem first;
    late ForwardedItem second;

    forwardsTest(
      'puts the Request back where it was, not above the others',
      items: () => [first = _request(), second = _otherRequest()],
      body: (viewer) async {
        double topOf(ForwardedItem item) =>
            viewer.tester.getTopLeft(viewer.title(item).first).dy;
        expect(topOf(first), lessThan(topOf(second)));

        await viewer.press(viewer.remove.last);
        viewer.expectGone(second);
        await viewer.press(viewer.inBar('Undo'));

        viewer.expectShown(second);
        expect(topOf(first), lessThan(topOf(second)));
      },
    );
  });

  group('The arrival of a Post that is over', () {
    late ForwardedItem post;

    forwardsTest(
      'can still be closed, which only clears it',
      items: () => [
        post = ForwardedItem(
          'Bpost00000001',
          'Lanterns by the river tonight',
          isPost: true,
          isOver: true,
        ),
      ],
      body: (viewer) async {
        await viewer.press(viewer.remove);

        expect(viewer.server.asked(RemovalWire.remove), isEmpty);
        viewer
          ..expectGone(post)
          ..expectNoRemovalActions();
      },
    );
  });

  group('A private note', () {
    for (final (name, path, make) in [
      ('pinned Request', activityPath, _request),
      ('watched Request', watchingPath, _watched),
    ]) {
      Future<void> openNote(Viewer viewer) async {
        final menu = path == activityPath
            ? find.byKey(RequestAttentionCard.overflowKey)
            : find.byKey(TestIds.key(TestIds.beaconOverflowMenu));
        await viewer.press(menu);
        await viewer.press(
          find.textContaining(RegExp(r'\bnote\b', caseSensitive: false)),
        );
        expect(find.text(viewer.l10n.inboxDismissDialogTitle), findsOneWidget);
      }

      late ForwardedItem item;

      forwardsTest(
        'is kept with a $name removed from its menu',
        path: path,
        items: () => [item = make()],
        body: (viewer) async {
          await openNote(viewer);
          await viewer.tester.enterText(
            find.byType(TextField).last,
            'Ask me in spring',
          );
          await viewer.press(
            find.text(viewer.l10n.buttonOk),
          );

          expect(viewer.server.asked(RemovalWire.remove), [
            {
              RemovalWire.remove.argument: item.id,
              RemovalWire.note: 'Ask me in spring',
            },
          ]);
          viewer.expectGone(item);
          expect(viewer.inBar('Undo'), findsOneWidget);

          await viewer.app.followLink(dismissedPath);
          expect(
            find.textContaining('Ask me in spring', findRichText: true),
            findsOneWidget,
          );
        },
      );

      forwardsTest(
        'that is not confirmed leaves a $name where it is',
        path: path,
        items: () => [item = make()],
        body: (viewer) async {
          await openNote(viewer);
          await viewer.tester.enterText(find.byType(TextField).last, 'Never');
          await viewer.press(
            find.text(viewer.l10n.buttonCancel),
          );

          expect(viewer.server.decisions, isEmpty);
          viewer.expectShown(item);
        },
      );
    }

    late ForwardedItem item;

    forwardsTest(
      'written earlier survives a plain removal',
      path: watchingPath,
      items: () => [item = _watched(note: 'After the holidays')],
      body: (viewer) async {
        await viewer.removeOnly();

        expect(viewer.server.asked(RemovalWire.remove), [
          {RemovalWire.remove.argument: item.id},
        ]);
        await viewer.app.followLink(dismissedPath);
        expect(
          find.textContaining('After the holidays', findRichText: true),
          findsOneWidget,
        );
      },
    );
  });

  group("Can't help", () {
    forwardsTest(
      'stays a separate answer to the sender, with its own dialog',
      items: () => [_request()],
      body: (viewer) async {
        expect(viewer.remove, findsOneWidget);

        await viewer.press(find.byKey(RequestAttentionCard.overflowKey));
        await viewer.press(find.text(viewer.l10n.actionCantHelp));

        expect(find.text(viewer.l10n.rejectionDialogTitle), findsOneWidget);
        expect(viewer.server.decisions, isEmpty);
        viewer.expectNoRemovalActions();
      },
    );
  });

  group('Messages in Activity', () {
    const question = 'Hear less from Sofia?';

    forwardsTest(
      'keep a quiet offer waiting until the removal message is gone',
      items: () => [_request()],
      body: (viewer) async {
        await viewer.removeOnly();

        offerQuietForwards(
          text: question,
          actions: [(label: 'Quieter', onPressed: () {})],
        );
        await viewer.app.settle();

        expect(find.text(question), findsNothing);
        expect(viewer.inBar('Not for me'), findsOneWidget);
        expect(viewer.inBar('Less from Alex'), findsOneWidget);
        expect(viewer.inBar('Undo'), findsOneWidget);

        var shown = 0;
        var visible = false;
        for (var step = 0; step < 240; step++) {
          await viewer.tester.pump(const Duration(milliseconds: 250));
          final now = find.text(question).evaluate().isNotEmpty;
          if (now) viewer.expectNoRemovalActions();
          if (now && !visible) shown++;
          visible = now;
        }
        expect(shown, 1);
      },
    );

    forwardsTest(
      'show a quiet offer at once when nothing else is up',
      items: () => [_request()],
      body: (viewer) async {
        var pressed = 0;

        offerQuietForwards(
          text: question,
          actions: [(label: 'Quieter', onPressed: () => pressed++)],
        );
        await viewer.app.settle();

        expect(find.text(question).hitTestable(), findsOneWidget);
        await viewer.press(find.text('Quieter'));
        expect(pressed, 1);
      },
    );

    /// Watches Activity until every message has had its time: how often the
    /// question came up, which is never beside what follows a removal.
    Future<int> timesAsked(Viewer viewer) async {
      var asked = 0;
      var visible = false;
      await viewer.watch(const Duration(seconds: 14), () {
        final now = viewer.asks;
        if (now) {
          viewer.expectNoRemovalActions();
          expect(find.text('Undo'), findsNothing);
        }
        if (now && !visible) asked++;
        visible = now;
      });
      return asked;
    }

    /// Three Requests of Alex; removing the third makes the server list an
    /// offer, and no hint says so.
    void thirdRemovalTest(
      String description,
      Future<void> Function(Viewer viewer) body,
    ) => quietOfferTest(
      description,
      offersFrom: const [],
      items: () => [
        for (var n = 1; n <= 3; n++)
          ForwardedItem('Bignored0000$n', 'Ignored errand $n'),
      ],
      arrange: (server) => server
        ..removalsUntilOffer = 3
        ..hintsAreLost = true,
      body: (viewer) async {
        for (var removal = 1; removal <= 3; removal++) {
          viewer.expectNoOffer(reason: 'before removal $removal');
          await viewer.press(viewer.remove.first);
        }
        expect(viewer.server.offers, hasLength(1));
        viewer.expectNoOffer(reason: 'the removal message comes first');
        for (final action in ['Not for me', 'Less from Alex', 'Undo']) {
          expect(viewer.inBar(action), findsOneWidget, reason: action);
        }
        await body(viewer);
      },
    );

    thirdRemovalTest(
      'let the third removal have its time before asking about the sender',
      (viewer) async {
        expect(await timesAsked(viewer), 1);
        viewer.expectOffer('Alex');
        expect(viewer.server.quietWrites, isEmpty);
      },
    );

    thirdRemovalTest(
      'ask nothing when Undo withdraws the offer',
      (viewer) async {
        await viewer.press(viewer.inBar('Undo'));

        expect(viewer.server.asked(RemovalWire.undo), hasLength(1));
        expect(await timesAsked(viewer), 0);
        viewer.server.addOffer(alexForwards);
        await viewer.reload();
        viewer.expectOffer('Alex', reason: 'a later offer is asked about');
      },
    );

    thirdRemovalTest(
      'ask nothing when «Less from» withdraws the offer',
      (viewer) async {
        await viewer.press(viewer.inBar('Less from Alex'));

        expect(viewer.server.askedQuiet(QuietWire.quietManually), hasLength(1));
        expect(await timesAsked(viewer), 0);
        viewer.server.addOffer(sofiaForwards);
        await viewer.reload();
        viewer.expectOffer('Sofia', reason: 'a later offer is asked about');
      },
    );

    quietOfferTest(
      'replace an open question and bring it back unanswered',
      offersFrom: const [sofiaForwards],
      body: (viewer) async {
        viewer.expectOffer('Sofia');

        await viewer.removeOnly();

        viewer.expectNoOffer(reason: 'the removal message is up');
        for (final action in ['Not for me', 'Less from Alex', 'Undo']) {
          expect(viewer.inBar(action), findsOneWidget, reason: action);
        }
        expect(await timesAsked(viewer), 1);
        viewer.expectOffer('Sofia');
        expect(viewer.server.quietWrites, isEmpty);
      },
    );

    late ForwardedItem first;
    late ForwardedItem second;

    forwardsTest(
      'are about the second item once it has been removed too',
      items: () => [first = _request(), second = _otherRequest()],
      body: (viewer) async {
        Finder closeOf(ForwardedItem item) => find.descendant(
          of: find.ancestor(
            of: viewer.title(item).first,
            matching: find.byType(RequestAttentionCard),
          ),
          matching: viewer.remove,
        );
        await viewer.press(closeOf(first));
        await viewer.press(closeOf(second));

        expect(find.byType(SnackBar), findsOneWidget);
        await viewer.press(viewer.inBar('Not for me'));
        await viewer.press(viewer.inBar('Undo'));

        expect(viewer.server.asked(RemovalWire.notForMe), [
          {RemovalWire.upgrade.argument: 'Dremoval2'},
        ]);
        expect(viewer.server.asked(RemovalWire.undo), [
          {RemovalWire.undo.argument: 'Dremoval2'},
        ]);
        viewer
          ..expectShown(second)
          ..expectGone(first);
      },
    );
  });
}
