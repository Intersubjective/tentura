@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/dashboard_calendar.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../../support/field_journey.dart';
import '../../../support/field_toolbar_checks.dart';
import '../../../support/phone_surface.dart';
import '../../../support/root_title_expectations.dart';
import '../../../support/statement_app_harness.dart';
import '../../../support/typography_expectations.dart';

final _bar = rootToolbar(find.byType(ConstellationScreen));
final _overview = find.byType(FieldOverview);
final _toggle = _in(_bar, fieldButton('view_mode'));
final _search = fieldButton('search');
final _more = fieldButton('more');
final _filters = fieldButton('filters');
const _labels = ['Обзор', 'Граф'];
const _modes = [ConstellationViewMode.overview, ConstellationViewMode.map];

Finder _in(Finder root, Finder matching) =>
    find.descendant(of: root, matching: matching);

void _expectBothModeIcons(WidgetTester tester) {
  expect(
    _in(_toggle, find.byIcon(Icons.grid_view_outlined)),
    findsOneWidget,
  );
  expect(_in(_toggle, find.byIcon(TenturaIcons.graph)), findsOneWidget);
}

Finder _segment(ConstellationViewMode mode) => find.byKey(
  TestIds.key(
    mode == ConstellationViewMode.overview
        ? TestIds.constellationAppBarViewModeOverview
        : TestIds.constellationAppBarViewModeMap,
  ),
);

void main() {
  setUpAll(loadBundledBodyFont);

  fieldTest(
    '375 dp EN: both segments keep their bounds when Graph adds More',
    (field) async {
      final tester = field.tester;
      List<Rect> bounds() => [
        tester.getRect(_toggle),
        for (final mode in _modes) tester.getRect(_in(_toggle, _segment(mode))),
      ];
      _expectView(field, ConstellationViewMode.overview);
      final before = bounds();
      await _show(field, ConstellationViewMode.map);
      expect(bounds(), before);
      await _show(field, ConstellationViewMode.overview);
      expect(bounds(), before);
    },
    window: kPhoneSurface,
    startInOverview: true,
    arrange: (server) => server.contacts = {alex.id: alex.displayName},
  );

  for (final (window, size, scale) in [
    ('phone with large text', kPhoneSurface, 1.3),
    ('desktop', const Size(1440, 900), 1.0),
    ('phone with normal text', kPhoneSurface, 1.0),
  ]) {
    final phone = size == kPhoneSurface;
    final checkWords = phone && scale == 1;
    late DateTime agendaDay;
    fieldTest(
      'The view toggle switches modes and keeps the route on $window',
      (field) async {
        final tester = field.tester;
        final semantics = tester.ensureSemantics();
        try {
          expect(MediaQuery.sizeOf(tester.element(_bar)), size);
          expect(
            MediaQuery.textScalerOf(tester.element(_bar)).scale(10),
            10 * scale,
          );
          expect(
            Localizations.localeOf(tester.element(_bar)),
            const Locale('ru'),
          );
          expect(field.server.fieldReads, greaterThan(0));
          expect(field.cubit.state.field!.directContactIds, contains(alex.id));
          _expectView(field, ConstellationViewMode.overview);
          _expectBothModeIcons(field.tester);
          final overview = _Toolbar.read(field);
          final dashboardOffset = await _selectDayAndScroll(field, agendaDay);

          await _show(field, ConstellationViewMode.map);
          _expectBothModeIcons(field.tester);
          final graph = _Toolbar.read(field);
          if (!checkWords) await _useGraphActions(field, phone: phone);
          final before = field.camera;
          field.cubit.graphController
            ..zoomBy(1.25)
            ..jumpToPosition(before.topLeft + const Offset(80, 65));
          await field.app.settle();
          final camera = field.camera;
          expect(camera.zoom, isNot(closeTo(before.zoom, 0.001)));
          expect((camera.topLeft - before.topLeft).distance, greaterThan(1));

          await _show(field, ConstellationViewMode.overview);
          _expectBothModeIcons(field.tester);
          final returned = _Toolbar.read(field);
          expect(_dashboardState(tester).selectedDay, agendaDay);
          expect(
            _scrollPosition(tester).pixels,
            closeTo(dashboardOffset, 0.01),
            reason: 'Opening the graph must not reset the dashboard scroll',
          );
          await _show(field, ConstellationViewMode.map);
          field.expectCamera(camera);

          final bars = [overview, graph, returned];
          if (checkWords) {
            expect(
              bars.map((bar) => bar.fullWords),
              everyElement(_labels),
              reason: 'Both words fit untruncated in the 375 dp title',
            );
          }
          expect(
            bars.map((bar) => bar.modes),
            everyElement(_modes),
            reason: 'One two-segment title toggle in each view, Overview first',
          );
          expect(bars.map((bar) => bar.selection), [
            {ConstellationViewMode.overview},
            {ConstellationViewMode.map},
            {ConstellationViewMode.overview},
          ]);
          expect(
            bars.map((bar) => bar.fieldTitles),
            everyElement(0),
            reason: 'The toggle replaces the separate Поле title',
          );
          expect(
            graph.overviewButtons,
            1,
            reason: 'Only the toggle offers a return to the dashboard',
          );
          expect(graph.extraReturnControls, 0);
          expect(bars.map((bar) => bar.names), everyElement(_labels));
          expect(graph.rect.left, closeTo(overview.rect.left, 1));
          expect(graph.rect.center.dy, closeTo(overview.rect.center.dy, 1));
          expect(
            [
              overview.rect.size,
              graph.rect.size,
              returned.rect.size,
            ].map((size) => size.width).toSet(),
            hasLength(1),
            reason:
                'Both mode icons stay visible so the toggle width is stable',
          );
          for (final bar in bars) {
            expect(
              bar.actions.map((action) => action.left),
              everyElement(greaterThanOrEqualTo(bar.rect.right)),
              reason: 'The toggle precedes each toolbar action',
            );
            if (phone && scale == 1.3) {
              expect(bar.targets, hasLength(2));
              expect(bar.targets, everyElement(greaterThanOrEqualTo(48)));
            }
          }
        } finally {
          semantics.dispose();
        }
      },
      window: size,
      locale: const Locale('ru'),
      textScale: scale,
      startInOverview: true,
      arrange: (server) {
        server.contacts = {alex.id: 'Алекс', ..._contacts};
        final today = dashboardDay(DateTime.now());
        agendaDay = dashboardWeek(today).firstWhere((day) => day != today);
        server.parts = {'requests': _requestsFor(agendaDay)};
      },
    );
  }
}

/// Snapshot each toolbar before switching so the full round trip is exercised
/// even when the current build has the legacy single-icon return button.
class _Toolbar {
  _Toolbar.read(FieldJourney field) {
    final tester = field.tester;
    expect(_toggle, findsOneWidget);
    rect = tester.getRect(_toggle);
    final widget = tester.widget(_toggle);
    if (widget is SegmentedButton<ConstellationViewMode>) {
      modes = widget.segments.map((segment) => segment.value).toList();
      selection = widget.selected;
    }
    fieldTitles = _in(_bar, find.text('Поле')).evaluate().length;
    overviewButtons = field.buttons('Обзор').length;
    final overviewIcons = find.byIcon(Icons.grid_view_outlined);
    extraReturnControls =
        _in(_bar, overviewIcons).evaluate().length -
        _in(_toggle, overviewIcons).evaluate().length +
        _in(_bar, find.byType(BackButton)).evaluate().length;
    actions = [
      for (final action in [
        _search,
        _more,
        _filters,
        for (final name in ['legend', 'select', 'create_here'])
          fieldButton(name),
      ])
        if (_in(_bar, action).hitTestable().evaluate().isNotEmpty)
          tester.getRect(_in(_bar, action)),
    ];
    final buttons = _in(_toggle, find.byType(TextButton));
    targets = [
      for (final button in buttons.evaluate())
        tester.getSize(find.byWidget(button.widget)).shortestSide,
    ];
    names = [
      for (final button in buttons.evaluate())
        for (final label in _labels)
          if (field
              .buttons(label)
              .any(
                (node) => semanticsRect(
                  node,
                ).contains(tester.getCenter(find.byWidget(button.widget))),
              ))
            label,
    ];
    fullWords = [
      for (final name in _labels)
        if (_isUntruncated(tester, _in(_toggle, find.text(name)))) name,
    ];
  }

  late final Rect rect;
  List<ConstellationViewMode>? modes;
  Set<ConstellationViewMode>? selection;
  late final int fieldTitles;
  late final int overviewButtons;
  late final int extraReturnControls;
  late final List<String> names;
  late final List<Rect> actions;
  late final List<double> targets;
  late final List<String> fullWords;
}

bool _isUntruncated(WidgetTester tester, Finder label) {
  if (label.evaluate().length != 1) return false;
  final paragraph = tester.renderObject<RenderParagraph>(label);
  return !paragraph.didExceedMaxLines &&
      paragraph.size.width >=
          paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5;
}

Future<void> _show(FieldJourney field, ConstellationViewMode mode) async {
  final segment = _in(_toggle, _segment(mode));
  expect(segment.hitTestable(), findsOneWidget);
  await field.tester.tap(segment);
  await field.app.settle();
  _expectView(field, mode);
}

void _expectView(FieldJourney field, ConstellationViewMode mode) {
  final map = mode == ConstellationViewMode.map;
  expect(field.cubit.state.viewMode, mode);
  expect(_overview, map ? findsNothing : findsOneWidget);
  if (map) expect(mapNode(accountA.id), findsOneWidget);
  expect(field.app.address, kPathConstellation);
  expect(field.tester.takeException(), isNull);
}

Future<void> _useGraphActions(FieldJourney field, {required bool phone}) async {
  final tester = field.tester;
  final other = phone ? _more : _filters;
  for (final action in [
    _search,
    other,
    if (phone) fieldButton('create_here'),
  ]) {
    expect(_in(_bar, action).hitTestable(), findsOneWidget);
  }
  if (phone) {
    final rects = [
      _toggle,
      _search,
      _more,
      fieldButton('create_here'),
    ].map(tester.getRect).toList();
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(
          rects[i].overlaps(rects[j]),
          isFalse,
          reason:
              'Toolbar targets ${rects[i]} and ${rects[j]} must not overlap',
        );
      }
    }
  }
  expect(fieldSearchInput, findsNothing);
  await field.openSearch();
  expect(fieldSearchInput.hitTestable(), findsOneWidget);
  await field.app.goBack();
  expect(fieldSearchInput, findsNothing);
  final filter = field.filter('location.any');
  expect(filter, findsNothing);
  if (phone) {
    await tester.tap(_more);
    await field.app.settle();
    final menuItem = fieldButton('more.filters');
    expect(_in(menuItem, find.text('Фильтры')).hitTestable(), findsOneWidget);
    await tester.tap(menuItem);
    await field.app.settle();
  } else {
    await field.openFilters();
  }
  expect(filter, findsOneWidget);
  await field.app.goBack();
  expect(filter, findsNothing);
  _expectView(field, ConstellationViewMode.map);
}

FieldDashboard _dashboardState(WidgetTester tester) =>
    tester.element(_overview).read<FieldDashboardCubit>().state;

ScrollPosition _scrollPosition(WidgetTester tester) {
  final scroll = _in(_overview, find.byType(SingleChildScrollView));
  final viewport = verticalRootScroll(scroll);
  return tester.state<ScrollableState>(viewport).position;
}

Future<double> _selectDayAndScroll(FieldJourney field, DateTime date) async {
  final tester = field.tester;
  expect(_dashboardState(tester).selectedDay, isNot(date));
  final name = DateFormat.yMMMMEEEEd('ru').format(date);
  final day = _in(
    find.byType(DashboardCalendar),
    find.bySemanticsLabel(RegExp('^${RegExp.escape(name)}(?:,|\$)')),
  );
  expect(day, findsOneWidget);
  await tester.ensureVisible(day);
  await field.app.settle();
  await tester.tap(day.hitTestable());
  await field.app.settle();
  expect(_dashboardState(tester).selectedDay, date);
  final position = _scrollPosition(tester);
  expect(position.maxScrollExtent, greaterThan(0));
  position.jumpTo(position.maxScrollExtent / 2);
  await field.app.settle();
  expect(position.pixels, greaterThan(1));
  return position.pixels;
}

final _contacts = {
  for (var i = 0; i < 6; i++) 'Ucontact000$i': 'Участник $i',
};

// The same agenda has enough rows to scroll even in the desktop columns.
List<Map<String, Object?>> _requestsFor(DateTime day) => [
  for (var i = 0; i < 16; i++)
    {
      '__typename': 'v2_ConstellationRequest',
      'id': 'Rrequest000$i',
      'title': 'Нужны книги $i',
      'authorId': alex.id,
      'status': 0,
      'startAt': DateTime(
        day.year,
        day.month,
        day.day,
        12,
        i,
      ).toUtc().toIso8601String(),
      'lastActivityAt': '2026-12-20T12:00:00Z',
      'hasCoordinates': false,
      'isMine': false,
      'viewerHasActiveHelpOffer': false,
      'viewerIsRoomParticipant': false,
      'viewerHasForwardEdge': false,
      'helpOfferCount': 0,
      'coverSource': 0,
      'has_unread': true,
    },
];
