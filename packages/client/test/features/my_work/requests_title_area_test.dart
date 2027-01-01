import 'dart:ui' show CheckedState, SemanticsAction, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/my_work_filter_display_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/requests_chip_row.dart';
import '../../support/requests_filter_sheet.dart' show smallRequestsPhone;
import '../inbox/posts_tab_wire_test_support.dart';
import 'requests_title_test_support.dart';
import '../../support/count_badge_expectations.dart';

const _filters = {
  'Active': MyWorkFilter.active,
  'Helping': MyWorkFilter.helpOffered,
  'Drafts': MyWorkFilter.drafts,
  'Archived': MyWorkFilter.archived,
};
const _sortLabels = ['Newest first', 'Oldest first', 'A–Z'];
const _scopeLabels = ['No extra filter', 'Created by me', 'All requests'];

Finder get _tune =>
    descendantOf(requestsBar, find.byTooltip('Filter and sort'));
Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void _expectRadios(WidgetTester tester, List<String> labels, String checked) {
  // RadioListTile merges its label and radio flags for assistive technology.
  final radios = tester.semantics
      .simulatedAccessibilityTraversal()
      .map((node) => node.getSemanticsData())
      .where((data) => data.flagsCollection.isInMutuallyExclusiveGroup)
      .toList();
  expect(
    // A choice may add a hint on its own line.
    radios.map((data) => data.label.split('\n').first),
    unorderedEquals([..._sortLabels, ..._scopeLabels]),
  );
  for (final label in labels) {
    final data = radios.singleWhere(
      (data) => data.label.split('\n').first == label,
    );
    expect(
      data.flagsCollection.isChecked != CheckedState.none,
      isTrue,
      reason: label,
    );
    expect(
      data.flagsCollection.isChecked,
      label == checked ? CheckedState.isTrue : CheckedState.isFalse,
      reason: label,
    );
  }
}

Finder _radio(WidgetTester tester, String label) {
  final sheet = find.byType(BottomSheet);
  if (sheet.evaluate().isNotEmpty) return descendantOf(sheet, find.text(label));
  // The expanded trigger can have the same visible label as a menu entry.
  // Only the entry exposes a checked state.
  final entries = find.text(label).evaluate().where((element) {
    final text = find.byElementPredicate((candidate) => candidate == element);
    return tester
            .getSemantics(text)
            .getSemanticsData()
            .flagsCollection
            .isChecked !=
        CheckedState.none;
  }).toSet();
  return find.byElementPredicate(entries.contains, description: '$label radio');
}

void _expectSelected(WidgetTester tester, String label, bool selected) {
  final chip = requestsChip(label);
  expect(chip, findsOneWidget);
  expect(
    tester.getSemantics(chip).getSemanticsData().flagsCollection.isSelected ==
        Tristate.isTrue,
    selected,
    reason: label,
  );
}

/// Each fade shows only while chips are hidden past its edge, and sits on it.
void _expectFades(
  WidgetTester tester, {
  required bool start,
  required bool end,
}) {
  final startFade = requestsFilterRowFade('start');
  final endFade = requestsFilterRowFade('end');
  expect(startFade, start ? findsOneWidget : findsNothing);
  expect(endFade, end ? findsOneWidget : findsNothing);
  // The phone layouts under test read left to right.
  final row = tester.getRect(requestsFilterRow);
  if (start) {
    expect(tester.getRect(startFade).left, closeTo(row.left, 0.5));
  }
  if (end) {
    expect(tester.getRect(endFade).right, closeTo(row.right, 0.5));
  }
}

void main() {
  setUpRequestsTitleTests();
  for (final size in const [Size(390, 800), Size(375, 667)]) {
    testWidgets(
      'Requests keeps creation and filtering but no account action at $size',
      (tester) async {
        await mountRequests(
          tester,
          stubRequestsDesk(loadedRequests(inProgress: 1)),
          size: size,
        );
        expect(requestsBar, findsOneWidget);
        for (final label in ['New request', 'Filter and sort']) {
          expect(
            descendantOf(requestsBar, find.byTooltip(label)).hitTestable(),
            findsOneWidget,
          );
        }
        expect(
          descendantOf(requestsBar, find.byType(TenturaAvatar)),
          findsNothing,
        );
        expect(
          descendantOf(requestsBar, find.byTooltip(requestsTestViewerName)),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final brightness in Brightness.values) {
    testWidgets(
      'Unread marker: the Requests Drafts chip keeps its neutral collection count in ${brightness.name}',
      (tester) async {
        final desk = stubRequestsDesk(loadedRequests(drafts: 2));
        await mountRequests(
          tester,
          desk,
          size: kPhoneSurface,
          brightness: brightness,
          locale: const Locale('ru'),
        );
        final chip = find.ancestor(
          of: requestsChip(lookupL10n(const Locale('ru')).myWorkFilterDrafts),
          matching: find.byType(FilterChip),
        );
        final badge = descendantOf(chip, countBadgeWithLabel('2'));
        final tt = tester.element(chip).tt;
        expectCountBadge(
          tester,
          badge: badge,
          count: '2',
          background: tt.neutralCounter,
          foreground: tt.onNeutralCounter,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Requests and Posts expose their chips under the shared filter row',
    (
      tester,
    ) async {
      await mountRequests(
        tester,
        stubRequestsDesk(loadedRequests(inProgress: 1)),
      );
      final row = find.byKey(TenturaFilterChipRow.scrollKey);
      final chips = descendantOf(row, find.byType(FilterChip));
      expect(row, findsOneWidget);
      expect(chips, findsNWidgets(4));
      expect(descendantOf(chips, find.text('Helping')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());

      final now = DateTime.now().toUtc();
      await withPostsTab(
        tester,
        size: requestsPhone,
        locale: const Locale('en'),
        wire: PostsTabWire([
          myPostsWireRow(
            id: 'Blive0000001',
            excerpt: 'An active post',
            lastActivityAt: now,
            expiresAt: now.add(const Duration(days: 1)),
          ),
        ]),
        body: (_) async {
          expect(find.text('An active post'), findsOneWidget);
          expect(row, findsOneWidget);
          expect(chips, findsNWidgets(4));
          expect(descendantOf(chips, find.text('Mine')), findsOneWidget);
        },
      );
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'Requests has its heading and two fixed phone actions in the bar in ${brightness.name} mode',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await mountRequests(
            tester,
            stubRequestsDesk(loadedRequests(inProgress: 1)),
            brightness: brightness,
          );
          // The bar carries the title: the first card starts right under the
          // filters.
          final heading = descendantOf(requestsBar, find.text('Requests'));
          expect(heading.hitTestable(), findsOneWidget);
          expect(requestsPageTitle, findsNothing);
          expect(
            descendantOf(requestsBar, find.byType(TenturaAvatar)),
            findsNothing,
          );

          for (final (label, icon) in [
            ('New request', Icons.add),
            ('Filter and sort', Icons.tune),
          ]) {
            final action = descendantOf(requestsBar, find.byTooltip(label));
            expect(action.hitTestable(), findsOneWidget);
            expect(descendantOf(action, find.byIcon(icon)), findsOneWidget);
            final data = tester.getSemantics(action).getSemanticsData();
            expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
            expect([data.label, data.tooltip], contains(label));
          }
          expect(
            descendantOf(requestsBar, find.byType(Tooltip)),
            findsNWidgets(2),
          );
          expect(find.byType(TenturaTitleFilterControls), findsNothing);
          expect(find.byType(PopupMenuButton<MyWorkFilter>), findsNothing);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'desktop sort stays anchored in the title alongside a separate bar add action in ${brightness.name} mode',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final desk = stubRequestsDesk(loadedRequests(inProgress: 1));
          await mountRequests(
            tester,
            desk,
            size: requestsTablet,
            brightness: brightness,
          );
          final trigger = find.text('Newest first');
          expect(trigger.hitTestable(), findsOneWidget);
          final popoverAnchor = tester.getRect(trigger);
          final triggerInBar = descendantOf(
            requestsBar,
            trigger,
          ).evaluate().isNotEmpty;
          await _tap(tester, trigger);
          expect(
            desk.sorts,
            isEmpty,
            reason: 'Opening the menu does not change order',
          );
          expect(
            triggerInBar,
            isFalse,
            reason: 'Sort belongs to the scrolling title area',
          );
          expect(find.byType(BottomSheet), findsNothing);
          _expectRadios(tester, _sortLabels, 'Newest first');
          final newestRadio = _radio(tester, 'Newest first');
          final row = find.ancestor(
            of: newestRadio,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is PopupMenuEntry<Object?> || widget is MenuItemButton,
            ),
          );
          expect(row, findsOneWidget);
          final firstRadio = tester.getRect(row);
          expect(firstRadio.top, lessThan(popoverAnchor.bottom + 120));
          expect(firstRadio.bottom, greaterThan(popoverAnchor.top - 120));
          expect(firstRadio.left, lessThan(popoverAnchor.right));
          expect(firstRadio.right, greaterThan(popoverAnchor.left));
          await _tap(tester, _radio(tester, 'Oldest first'));
          expect(desk.sorts, [MyWorkSort.oldest]);
          for (final label in [..._sortLabels, ..._scopeLabels]) {
            expect(
              _radio(tester, label),
              findsNothing,
              reason: 'Menu must close after selection',
            );
          }
          expect(find.text('Show'), findsNothing);
          expect(find.text('Newest first'), findsNothing);
          final updatedTrigger = find.text('Oldest first');
          expect(updatedTrigger.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(updatedTrigger).center.dy,
            closeTo(popoverAnchor.center.dy, 1),
          );
          await _tap(tester, updatedTrigger);
          _expectRadios(tester, _sortLabels, 'Oldest first');
          expect(desk.sorts, [MyWorkSort.oldest]);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(requestsAdd('New request').hitTestable(), findsOneWidget);
          expect(
            descendantOf(requestsBar, find.byIcon(Icons.add)),
            findsOneWidget,
          );
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  for (final (size, scale) in const [
    (Size(375, 667), 1.3),
    (Size(768, 1024), 1.0),
    (Size(1440, 900), 1.0),
    (Size(667, 375), 1.0),
  ]) {
    testWidgets(
      'Russian Requests at $size and ${scale}x text fits its heading and controls',
      (tester) async {
        await mountRequests(
          tester,
          stubRequestsDesk(loadedRequests(inProgress: 1)),
          size: size,
          locale: const Locale('ru'),
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Запросы').hitTestable(), findsOneWidget);
        if (size == requestsDesktop) {
          expect(requestsBar, findsNothing);
          return;
        }
        final add = requestsAdd('Новый запрос');
        expect(add, findsOneWidget);
        expect(add.hitTestable(), findsOneWidget);
        final button = tester.getRect(add);
        expect((Offset.zero & size).intersect(button), button);
      },
    );
  }

  testWidgets(
    'on a phone the heading and Filter and sort stay fixed over the list',
    (tester) async {
      await mountRequests(
        tester,
        stubRequestsDesk(loadedRequests(inProgress: 14)),
      );
      final heading = descendantOf(requestsBar, find.text('Requests'));
      final headingRect = tester.getRect(heading);
      final actionCenter = tester.getCenter(_tune);
      final controller = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      expect(controller.position.maxScrollExtent, greaterThan(300));
      controller.jumpTo(300);
      await tester.pumpAndSettle();
      expect(controller.offset, 300);
      expect(heading.hitTestable(), findsOneWidget);
      expect(tester.getRect(heading), headingRect);
      expect(_tune.hitTestable(), findsOneWidget);
      expect(tester.getCenter(_tune), actionCenter);
    },
  );

  testWidgets(
    'primary filter chips appear in order, select exclusively and omit a zero badge',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final desk = stubRequestsDesk(
          loadedRequests(inProgress: 1, helping: 1),
        );
        await mountRequests(tester, desk, size: requestsTablet);
        expect(requestsChipRow, findsOneWidget);
        expect(
          descendantOf(requestsChipRow, find.byType(FilterChip)),
          findsNWidgets(4),
        );
        final x = <double>[];
        for (final label in _filters.keys) {
          expect(requestsChip(label).hitTestable(), findsOneWidget);
          x.add(tester.getCenter(requestsChip(label)).dx);
        }
        expect(x, orderedEquals([...x]..sort()));
        expect(
          descendantOf(requestsChipRow, find.byType(TenturaCountBadge)),
          findsNothing,
        );
        for (final label in ['Active', 'Helping', 'Drafts', 'Archived']) {
          _expectSelected(tester, label, label == 'Active');
        }
        for (final label in ['Helping', 'Drafts', 'Archived', 'Active']) {
          await _tap(tester, requestsChip(label));
          for (final candidate in _filters.keys) {
            _expectSelected(tester, candidate, candidate == label);
          }
          expect(find.text('Help offered'), findsNothing);
        }
        expect(desk.filters, [
          MyWorkFilter.helpOffered,
          MyWorkFilter.drafts,
          MyWorkFilter.archived,
          MyWorkFilter.active,
        ]);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'phone sort sheet opens without cycling and remembers the chosen radio',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        final desk = stubRequestsDesk(loadedRequests(inProgress: 1));
        await mountRequests(tester, desk);
        await _tap(tester, _tune);
        expect(desk.sorts, isEmpty);
        expect(find.byType(BottomSheet), findsOneWidget);
        _expectRadios(tester, _sortLabels, 'Newest first');
        expect(
          descendantOf(find.byType(BottomSheet), find.text('Show')),
          findsOneWidget,
        );
        _expectRadios(tester, _scopeLabels, 'No extra filter');
        await _tap(tester, _radio(tester, 'Oldest first'));
        expect(desk.sorts, [MyWorkSort.oldest]);
        expect(find.byType(BottomSheet), findsNothing);
        await _tap(tester, _tune);
        _expectRadios(tester, _sortLabels, 'Oldest first');
        expect(desk.sorts, [MyWorkSort.oldest]);
      } finally {
        semantics.dispose();
      }
    },
  );

  for (final compact in [true, false]) {
    final surface = compact ? 'phone sheet' : 'desktop menu';
    final size = compact ? requestsPhone : requestsTablet;
    for (final filter in _filters.entries) {
      testWidgets(
        '$surface: Show is set to None when ${filter.key} is selected',
        (
          tester,
        ) async {
          final semantics = tester.ensureSemantics();
          try {
            final desk = stubRequestsDesk(
              loadedRequests(
                inProgress: 1,
                helping: 1,
              ).copyWith(filter: filter.value),
            );
            await mountRequests(tester, desk, size: size);
            await _tap(tester, compact ? _tune : find.text('Newest first'));
            final sheet = find.byType(BottomSheet);
            expect(sheet, compact ? findsOneWidget : findsNothing);
            expect(
              compact
                  ? descendantOf(sheet, find.text('Show'))
                  : find.text('Show'),
              findsOneWidget,
            );
            _expectRadios(tester, _scopeLabels, 'No extra filter');
            expect(desk.filters, isEmpty);
            if (compact && filter.value == MyWorkFilter.helpOffered) {
              expect(descendantOf(sheet, find.text('Helping')), findsOneWidget);
              expect(find.text('Help offered'), findsNothing);
            }
          } finally {
            semantics.dispose();
          }
        },
      );
    }

    for (final (label, filter) in [
      ('Created by me', MyWorkFilter.authored),
      ('All requests', MyWorkFilter.all),
    ]) {
      testWidgets(
        '$surface: $label adds a removable scope after Archived and restores Active on removal',
        (tester) async {
          final semantics = tester.ensureSemantics();
          try {
            final desk = stubRequestsDesk(
              loadedRequests(inProgress: 1, helping: 1),
            );
            await mountRequests(
              tester,
              desk,
              size: size,
            );
            final trigger = compact ? _tune : find.text('Newest first');
            final sheet = find.byType(BottomSheet);
            await _tap(tester, trigger);
            expect(sheet, compact ? findsOneWidget : findsNothing);
            expect(find.text('Show'), findsOneWidget);
            _expectRadios(tester, _scopeLabels, 'No extra filter');
            await _tap(tester, _radio(tester, label));
            expect(desk.filters, [filter]);
            expect(_radio(tester, label), findsNothing);
            expect(sheet, findsNothing);
            expect(requestsChip(label).hitTestable(), findsOneWidget);
            _expectSelected(tester, label, true);
            _expectSelected(tester, 'Active', false);
            expect(
              tester.getRect(requestsChip(label)).left,
              greaterThan(tester.getRect(requestsChip('Archived')).right),
            );
            final remove = descendantOf(
              requestsChipRow,
              find.byWidgetPredicate(
                (widget) =>
                    widget is Tooltip &&
                    RegExp(
                      r'^(Remove|Delete)\b',
                    ).hasMatch(widget.message ?? ''),
                description: 'scope chip remove action',
              ),
            );
            await _tap(tester, remove);
            expect(desk.filters, [filter, MyWorkFilter.active]);
            expect(requestsChip(label), findsNothing);
            _expectSelected(tester, 'Active', true);
          } finally {
            semantics.dispose();
          }
        },
      );
    }
  }

  for (final locale in [const Locale('en'), const Locale('ru')]) {
    test(
      'filter display labels name Helping and the two extra scopes in $locale',
      () {
        final l10n = lookupL10n(locale);
        List<String> labels({required bool forChip}) => [
          for (final filter in [
            MyWorkFilter.helpOffered,
            MyWorkFilter.authored,
            MyWorkFilter.all,
          ])
            myWorkFilterDisplayLabel(l10n, filter, forTopBarChip: forChip),
        ];
        final menu = labels(forChip: false);
        expect(
          labels(forChip: true),
          menu,
          reason: 'Chip and menu use the same labels',
        );
        if (locale.languageCode == 'en') {
          expect(menu, ['Helping', 'Created by me', 'All requests']);
        } else {
          // The Russian translations need not use one exact phrasing.
          expect(menu, [
            'Помогаю',
            matches(RegExp('[А-Яа-яЁё]')),
            matches(RegExp('[А-Яа-яЁё]')),
          ]);
          expect(menu[1], isNot('Мои'));
          expect(menu[2], isNot('Все'));
        }
      },
    );
  }

  testWidgets(
    'Russian phone at 130% text keeps the chip row scrollable without overflow',
    (tester) async {
      const ru = Locale('ru');
      await mountRequests(
        tester,
        stubRequestsDesk(loadedRequests(inProgress: 2, drafts: 3)),
        size: const Size(375, 667),
        locale: ru,
        textScale: 1.3,
      );
      final context = tester.element(requestsChipRow);
      expect(MediaQuery.sizeOf(context), const Size(375, 667));
      expect(MediaQuery.textScalerOf(context).scale(10), closeTo(13, 0.001));
      expect(find.text(lookupL10n(ru).myWork).hitTestable(), findsOneWidget);
      final horizontal = descendantOf(
        requestsChipRow,
        find.byWidgetPredicate(
          (w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.horizontal,
        ),
      );
      expect(horizontal, findsOneWidget);
      final scroll = tester.state<ScrollableState>(horizontal).position;
      final archived = requestsChip(lookupL10n(ru).myWorkFilterArchived);
      final active = requestsChip(lookupL10n(ru).myWorkFilterActive);
      expect(active.hitTestable(), findsOneWidget);
      final before = tester.getTopLeft(active);
      expect(scroll.maxScrollExtent, greaterThan(0));
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'No layout overflow after horizontal scrolling',
      );
      expect(scroll.pixels, greaterThan(0));
      if (active.evaluate().isNotEmpty) {
        expect(tester.getTopLeft(active).dx, lessThan(before.dx));
      }
      expect(archived.hitTestable(), findsOneWidget);
    },
  );

  for (final phone in [kPhoneSurface, smallRequestsPhone]) {
    final surface = '${phone.width.toInt()}×${phone.height.toInt()}';
    const ru = Locale('ru');

    testWidgets(
      'Russian $surface: the overflowing chip row fades its trailing edge and '
      'every filter can be dragged wholly into view',
      (tester) async {
        final l10n = lookupL10n(ru);
        final labels = [
          for (final filter in _filters.values)
            myWorkFilterDisplayLabel(l10n, filter, forTopBarChip: true),
        ];
        await mountRequests(
          tester,
          stubRequestsDesk(loadedRequests(inProgress: 1)),
          size: phone,
          locale: ru,
        );
        await settleRequestsFilterRow(tester);
        final position = requestsFilterRowPosition(tester);
        expect(position.pixels, 0);
        expect(position.maxScrollExtent, greaterThan(0));
        _expectFades(tester, start: false, end: true);

        final reached = <String>{};
        void collect() => reached.addAll(
          labels.where((label) => isWhollyInFilterRow(tester, label)),
        );
        collect();
        for (var step = 0; step < 30 && position.extentAfter > 0.5; step++) {
          await dragRequestsFilterRow(tester, -40);
          collect();
          _expectFades(
            tester,
            start: position.extentBefore > 0.5,
            end: position.extentAfter > 0.5,
          );
        }
        expect(reached, unorderedEquals(labels));
      },
    );

    testWidgets(
      'Russian $surface: dragging to the end of the chip row reveals a whole '
      'tappable Archive chip and moves the fade to the leading edge',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final l10n = lookupL10n(ru);
          final archived = l10n.myWorkFilterArchived;
          final desk = stubRequestsDesk(loadedRequests(inProgress: 1));
          await mountRequests(tester, desk, size: phone, locale: ru);
          await settleRequestsFilterRow(tester);
          _expectSelected(tester, l10n.myWorkFilterActive, true);
          expect(isWhollyInFilterRow(tester, archived), isFalse);
          _expectFades(tester, start: false, end: true);

          await dragRequestsFilterRow(tester, -2000);
          expect(isWhollyInFilterRow(tester, archived), isTrue);
          _expectFades(tester, start: true, end: false);

          await tester.tap(requestsFilterChip(archived));
          await settleRequestsFilterRow(tester);
          expect(desk.filters, [MyWorkFilter.archived]);
          _expectSelected(tester, archived, true);
          expect(isWhollyInFilterRow(tester, archived), isTrue);
          _expectFades(tester, start: true, end: false);

          await dragRequestsFilterRow(tester, 2000);
          _expectFades(tester, start: false, end: true);
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  testWidgets(
    'the Requests chip row has no edge fade while all filters fit and gains a '
    'trailing fade when the window narrows to a phone',
    (tester) async {
      await mountRequests(
        tester,
        stubRequestsDesk(loadedRequests(inProgress: 1)),
        size: requestsTablet,
        locale: const Locale('ru'),
      );
      await settleRequestsFilterRow(tester);
      expect(requestsFilterRowPosition(tester).maxScrollExtent, 0);
      _expectFades(tester, start: false, end: false);

      tester.view.physicalSize = kPhoneSurface;
      await settleRequestsFilterRow(tester);
      expect(
        requestsFilterRowPosition(tester).maxScrollExtent,
        greaterThan(0),
      );
      _expectFades(tester, start: false, end: true);

      tester.view.physicalSize = requestsTablet;
      await settleRequestsFilterRow(tester);
      expect(requestsFilterRowPosition(tester).maxScrollExtent, 0);
      _expectFades(tester, start: false, end: false);
    },
  );
}
