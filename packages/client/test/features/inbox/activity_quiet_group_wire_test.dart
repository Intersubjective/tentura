// Quiet forwards stand in one collapsed group at the end of Activity. The
// whole app runs here over faked HTTP: what the server answers for the Quiet
// list, the pinned forwards and the feed is what the viewer sees.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/home/ui/widget/friends_navbar_item.dart';
import 'package:tentura/features/home/ui/widget/inbox_navbar_item.dart';

import '../../support/statement_app_harness.dart';
import 'activity_forward_removal_support.dart';
import 'activity_quiet_group_support.dart';

const _alexInRussian = (id: 'Ualexforward1', name: 'Алекс');

void main() {
  group('Three quiet forwards of one person', () {
    for (final (locale, person, title) in [
      (const Locale('en'), alexForwards, 'Quiet: Alex · 3'),
      (const Locale('ru'), _alexInRussian, 'Тихо: Алекс · 3'),
    ]) {
      late List<ForwardedItem> quiet;

      quietGroupTest(
        'are one collapsed «$title» below everything else, opened and closed '
        'by its header',
        locale: locale,
        items: () => [
          ...quiet = [
            quietRequest(1, from: [person]),
            quietPost(2, from: [person]),
            quietRequest(3, from: [person]),
          ],
          usualRequest(),
          usualPost(),
        ],
        body: (viewer, group) async {
          group.expectHeader(title);
          expect(
            group.normalItems,
            ['Busualreq0001', 'Busualpst0001'],
            reason: 'both usual items stand above the group',
          );
          quiet.forEach(group.expectNotBuilt);

          await group.toggle();

          group.expectHeader(title);
          expect(group.items, [for (final item in quiet) item.id]);
          quiet.forEach(viewer.expectShown);

          await group.toggle();

          group.expectHeader(title);
          expect(group.items, isEmpty);
          quiet.forEach(viewer.expectGone);
        },
      );
    }
  });

  group('The counters of Activity', () {
    late ForwardedItem quiet;

    quietGroupTest(
      'are the same with quiet forwards as without them',
      items: () => [
        quiet = quietRequest(1),
        quietPost(2),
        usualRequest(),
        usualPost(),
      ],
      body: (viewer, group) async {
        void expectCounts(String when) {
          expect(
            find.text('1 for you · 1 update'),
            findsOneWidget,
            reason: when,
          );
          final forYou = find.text(viewer.l10n.activityForYouTitle);
          expect(forYou, findsOneWidget, reason: when);
          final heading = find
              .ancestor(of: forYou, matching: find.byType(Row))
              .first;
          expect(
            find.descendant(of: heading, matching: find.text('1')),
            findsOneWidget,
            reason: 'the For You count $when',
          );
        }

        group.expectHeader('Quiet: Alex · 2');
        expectCounts('while the group is closed');

        await group.toggle();

        expect(group.items, hasLength(2));
        expectCounts('while the group is open');

        // The same Activity once nothing in it is quiet.
        for (final item in viewer.server.items.where((i) => i.isQuiet)) {
          item
            ..arrived = false
            ..status = statusDismissed;
        }
        viewer.server.hint(RealtimeEntityKind.inboxItem, quiet.id);
        await viewer.app.settle();

        group.expectNoGroup();
        expectCounts('without quiet forwards');
      },
    );

    late ForwardedItem request;
    late ForwardedItem post;

    quietGroupTest(
      'are empty when everything is quiet: one group with both kinds, and '
      'nothing above it',
      items: () => [request = quietRequest(1), post = quietPost(2)],
      body: (viewer, group) async {
        group.expectHeader('Quiet: Alex · 2');

        await group.toggle();

        expect(group.items, [request.id, post.id]);
        expect(group.normalItems, isEmpty);
        for (final item in [request, post]) {
          expect(
            viewer.tester.getTopLeft(viewer.title(item).first).dy,
            greaterThan(viewer.tester.getRect(group.header).bottom),
          );
        }
        expect(find.textContaining('for you'), findsNothing);
        expect(find.textContaining(RegExp(r'\d updates?$')), findsNothing);
        expect(
          find.descendant(
            of: find.byType(InboxNavbarItem),
            matching: find.byType(Badge),
          ),
          findsNothing,
          reason: 'the dot of the Activity tab',
        );
      },
    );
  });

  group('The header', () {
    late ForwardedItem item;

    quietGroupTest(
      'names everybody who forwarded one item and counts it once',
      items: () => [
        item = quietRequest(1, from: const [alexForwards, sofiaForwards]),
      ],
      body: (viewer, group) async {
        group.expectHeader('Quiet: Alex, Sofia · 1');

        await group.toggle();

        expect(group.items, [item.id]);
      },
    );

    quietGroupTest(
      'names a person of several items once',
      items: () => [
        quietRequest(1),
        quietPost(2, from: const [sofiaForwards]),
        quietRequest(3),
      ],
      body: (viewer, group) async => group.expectHeader(
        'Quiet: Alex, Sofia · 3',
      ),
    );

    quietGroupTest(
      'is missing while the server has no quiet items, and comes with the '
      'first one',
      items: () => [usualRequest()],
      body: (viewer, group) async {
        group.expectNoGroup();

        final arrived = quietRequest(1);
        viewer.server.items.add(arrived);
        viewer.server.hint(RealtimeEntityKind.inboxItem, arrived.id);
        await viewer.app.settle();

        group.expectHeader('Quiet: Alex · 1');
      },
    );
  });

  quietGroupTest(
    'The open group is closed again when the viewer comes back to Activity '
    'from another tab',
    items: () => [quietRequest(1)],
    body: (viewer, group) async {
      await group.toggle();
      expect(group.items, hasLength(1));

      await viewer.press(find.byType(FriendsNavbarItem));
      group.expectNoGroup(reason: 'another tab is shown');
      await viewer.press(find.byType(InboxNavbarItem));

      group.expectHeader('Quiet: Alex · 1');
      expect(group.items, isEmpty);
    },
  );

  group('More quiet forwards than one page', () {
    late List<ForwardedItem> quiet;

    quietGroupTest(
      'are all counted at once, and the rest is read at the end of the open '
      'group',
      items: () => quiet = [
        for (var number = 1; number <= 25; number++) quietRequest(number),
      ],
      body: (viewer, group) async {
        List<String> further() => [
          ...viewer.server.quietCursors.whereType<String>(),
        ];

        group.expectHeader('Quiet: Alex · 25');
        expect(further(), isEmpty, reason: 'only the first page was read');

        await group.toggle();
        expect(further(), isEmpty, reason: 'its end is not on screen yet');

        final page = find.byType(CustomScrollView).hitTestable().first;
        for (var drag = 0; drag < 12 && further().isEmpty; drag++) {
          await viewer.tester.drag(page, const Offset(0, -1500));
          await viewer.app.settle(rounds: 4);
        }
        await viewer.app.settle();

        expect(further(), [ForwardsServer.quietCursorAfter(quiet[19])]);

        // Enough room for all of them at the same time.
        viewer.tester.view.physicalSize = const Size(375, 16000);
        await viewer.app.settle();

        group.expectHeader('Quiet: Alex · 25');
        expect(group.items, [for (final item in quiet) item.id]);
        expect(further(), hasLength(1));
      },
    );
  });

  group('Beside usual forwards', () {
    late ForwardedItem usual;
    late ForwardedItem first;
    late ForwardedItem second;

    quietGroupTest(
      'a quiet Request stands in the group, until a usual forward of it moves '
      'it to the main stream',
      items: () => [
        usual = usualRequest(),
        first = quietRequest(1),
        second = quietRequest(2),
      ],
      body: (viewer, group) async {
        group.expectHeader('Quiet: Alex · 2');
        await group.toggle();
        expect(group.normalItems, [usual.id]);
        expect(group.items, [first.id, second.id]);

        first.isQuiet = false;
        viewer.server
          ..hint(RealtimeEntityKind.inboxItem, first.id)
          ..hint(RealtimeEntityKind.notification, accountA.id);
        await viewer.app.settle();

        group.expectHeader('Quiet: Alex · 1');
        expect(group.normalItems, unorderedEquals([usual.id, first.id]));
        expect(group.items, [second.id]);
      },
    );

    quietGroupTest(
      'a later forward of somebody shown as usual again joins the main stream',
      quiets: [manualQuiet(alexForwards)],
      items: () => [first = quietRequest(1)],
      body: (viewer, group) async {
        group.expectHeader('Quiet: Alex · 1');
        await group.toggle();
        await viewer.press(group.controlOf(alexForwards));

        final later = usualRequest();
        viewer.server.items.add(later);
        viewer.server
          ..hint(RealtimeEntityKind.inboxItem, later.id)
          ..hint(RealtimeEntityKind.notification, accountA.id);
        await viewer.app.settle();

        expect(group.normalItems, [later.id]);
        expect(group.items, [first.id]);
        group.expectHeader('Quiet: Alex · 1');
      },
    );
  });

  group('A live event of a quietly forwarded Request', () {
    late ForwardedItem item;
    late ForwardedItem other;

    quietGroupTest(
      'has its row and its count in the main stream, and the Request stays in '
      'the group',
      items: () => [
        item = quietRequest(1, events: [quietReply]),
        other = quietRequest(2),
      ],
      body: (viewer, group) async {
        group.expectHeader('Quiet: Alex · 2');
        expect(group.normalItems, [item.id]);
        expect(find.text('1 update'), findsOneWidget);

        await group.toggle();

        expect(group.normalItems, [item.id]);
        final event = find.textContaining(
          quietReply.text,
          findRichText: true,
        );
        expect(event, findsWidgets);
        expect(
          viewer.tester.getRect(event.first).bottom,
          lessThan(viewer.tester.getRect(group.header).top),
          reason: 'the event is told in the main stream',
        );
        expect(group.items, [item.id, other.id]);
        expect(find.text('1 update'), findsOneWidget);
        group.expectHeader('Quiet: Alex · 2');
      },
    );
  });
}
