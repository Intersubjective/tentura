import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/data/database/database.dart' show Database, Value;
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/domain/port/constellation_activity_port.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/dashboard/network/dashboard_network.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news_row.dart';
import 'package:tentura/features/constellation/ui/screen/field_dashboard_screen.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../../../support/constellation_activity_wire_fixture.dart';
import '../../../../support/fake_app_navigator.dart';
import '../../../../support/field_journey.dart';
import '../../../../support/field_search_wire.dart';
import '../../../../support/statement_app_harness.dart';
import '../dashboard_fixture.dart' show replaceDashboardHides;
import '../dashboard_server_fixture.dart';
import 'news_expectations.dart';

const _closed = 'Need tools';
const _help = 'Paint fence';
const _shared = 'Fix the shed';
const _late = 'Repair bench';
const _undo = 'Отменить';
const _markAll = 'Отметить всё прочитанным';
const _wide = Size(1440, 900);
const _ru = Locale('ru');

const _requests = [
  ('request-1', 'Bring seeds'),
  ('request-2', 'Move pots'),
  ('request-3', 'Plant bulbs'),
];
const _previewTitles = ['Bring seeds', _closed, _help];
const _fullTitles = [..._previewTitles, 'Move pots', 'Plant bulbs'];

Map<String, Object?> _transition(
  String type,
  String id,
  String title, {
  String occurredAt = '2026-12-19T13:00:00Z',
}) => {
  '__typename': 'v2_ConstellationFieldEvent',
  'key': '$type:$id:1',
  'type': type,
  'beaconId': id,
  'title': title,
  'occurredAt': occurredAt,
  'authorId': 'event-author',
  'authorName': 'Анна',
  'authorImage': null,
};

final _closure = _transition('closure', 'closed-request', _closed);
final _enough = _transition('enoughHelp', 'help-request', _help);

final class _EventWire {
  _EventWire(this.events);
  List<Map<String, Object?>> events;

  void install(StatementApp app) {
    // This is a separate root query, not a field of ConstellationFieldFetch.
    app.peer.surroundings['constellationFieldEvents'] = _response;
  }

  Map<String, Object?> _response(String _) => {
    '__typename': 'v2_ConstellationFieldEvents',
    'capped': false,
    'events': events,
  };
}

void _arrange(
  FieldSearchServer server, {
  Iterable<(String, String)> requests = _requests,
  bool helpers = false,
}) {
  server
    ..contacts = {alex.id: alex.displayName}
    ..parts = {
      'requestsCapped': false,
      'requests': [
        for (final (id, title) in requests)
          {
            ...fieldRequest(id, title),
            if (helpers)
              'admittedHelpers': {
                'total': 1,
                'people': [
                  {'displayName': 'Мария'},
                ],
              },
          },
      ],
    };
}

Finder get _preview =>
    inSurface(find.byType(FieldOverview), find.byType(DashboardNews));
Finder get _full =>
    inSurface(find.byType(FieldDashboardScreen), find.byType(DashboardNews));
Finder _rows(Finder surface) =>
    inSurface(surface, find.byType(DashboardNewsRow));

Iterable<RenderParagraph> _titleParagraphs(Finder row) {
  final paragraphs = find.byElementPredicate(
    (e) => e is RenderObjectElement && e.renderObject is RenderParagraph,
  );
  final decorations = {
    ...inSurface(
      inSurface(row, find.byType(TenturaAvatar)),
      paragraphs,
    ).evaluate(),
    ...inSurface(inSurface(row, find.byType(Icon)), paragraphs).evaluate(),
  };
  return inSurface(row, paragraphs)
      .evaluate()
      .where((e) => !decorations.contains(e))
      .map((e) => e.renderObject! as RenderParagraph);
}

List<String> _titles(Finder surface) => [
  for (var i = 0; i < _rows(surface).evaluate().length; i++)
    for (final paragraph in _titleParagraphs(_rows(surface).at(i)))
      paragraph.text.toPlainText(includeSemanticsLabels: false),
];

Future<void> _reach(FieldJourney field, Finder target) async {
  expect(target, findsOneWidget);
  await field.tester.ensureVisible(target);
  await field.app.settle(rounds: 2);
  expect(target.hitTestable(), findsOneWidget);
}

Future<void> _press(FieldJourney field, Finder target) async {
  await _reach(field, target);
  await field.tester.tap(target);
  await field.app.settle(rounds: 7);
}

Future<Finder> _openAll(FieldJourney field, {bool russian = true}) async {
  await _press(field, inSurface(_preview, find.text(russian ? 'Все' : 'All')));
  expect(_full, findsOneWidget);
  return _full;
}

Future<void> _dismissEventRow(
  FieldJourney field,
  Finder row,
  String title,
) async {
  final tester = field.tester;
  if (eventRowsUsePhoneDismiss(tester)) {
    final grip = inSurface(row, find.text(title, findRichText: true));
    await _reach(field, grip);
    await tester.drag(grip, const Offset(-130, 0));
    await field.app.settle(rounds: 7);
    return;
  }
  await _press(field, inSurface(row, find.byType(TenturaDismissButton)));
}

Finder _title(Finder row, String title) =>
    inSurface(row, find.text(title, findRichText: true));

void _count(int number) => expect(
  inSurface(
    inSurface(_preview, find.byType(TenturaSectionHeader)),
    find.text('$number'),
  ),
  findsOneWidget,
);

// Find the painted decoration behind the icon rather than assuming how the
// feature composes the design-system badge and the author avatar.
({Rect rect, Color color}) _badge(
  WidgetTester tester,
  Finder row,
  IconData icon,
) {
  final glyph = inSurface(row, find.byIcon(icon));
  expect(glyph, findsOneWidget);
  final glyphRect = tester.getRect(glyph);
  final backgrounds = inSurface(
    row,
    find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color != null,
    ),
  );
  final discs = [
    for (var i = 0; i < backgrounds.evaluate().length; i++)
      if (tester.getSize(backgrounds.at(i)) == const Size.square(16) &&
          tester.getRect(backgrounds.at(i)).contains(glyphRect.center))
        backgrounds.at(i),
  ];
  expect(
    discs,
    hasLength(1),
    reason: 'One 16 × 16 px badge surrounds the glyph',
  );
  final disc = discs.single;
  return (
    rect: tester.getRect(disc),
    color:
        (tester.widget<DecoratedBox>(disc).decoration as BoxDecoration).color!,
  );
}

void _appearance(
  FieldJourney field,
  Finder row,
  String title,
  IconData? glyph,
) {
  final tester = field.tester;
  expect(row, findsOneWidget);
  expect(
    _titleParagraphs(
      row,
    ).map((p) => p.text.toPlainText(includeSemanticsLabels: false)),
    [title],
  );
  final avatar = inSurface(row, find.byType(TenturaAvatar));
  expect(avatar, findsOneWidget);
  expect(tester.getSize(avatar), const Size.square(32));
  if (glyph == null) {
    expect(inSurface(row, find.byType(TenturaAvatarBadge)), findsNothing);
    if (eventRowsUsePhoneDismiss(tester)) {
      expect(
        tester
            .widget<TenturaDismissButton>(
              inSurface(row, find.byType(TenturaDismissButton)),
            )
            .keyboardOnly,
        isTrue,
      );
    } else {
      expect(
        tester
            .widgetList<Icon>(inSurface(row, find.byType(Icon)))
            .map((w) => w.icon),
        [Icons.close],
      );
    }
    return;
  }
  expect(tester.widget<TenturaAvatar>(avatar).profile.id, 'event-author');
  expect(tester.widget<TenturaAvatar>(avatar).profile.displayName, 'Анна');
  final badge = _badge(tester, row, glyph);
  final avatarRect = tester.getRect(avatar);
  final rowRect = tester.getRect(row);
  expect(badge.rect.center.dx, greaterThan(avatarRect.center.dx));
  expect(badge.rect.center.dy, greaterThan(avatarRect.center.dy));
  expect(avatarRect.overlaps(badge.rect), isTrue);
  expect(badge.rect, rowRect.intersect(badge.rect));
  if (glyph == Icons.check) {
    expect(badge.color, tester.element(row).tt.good);
  } else {
    final purple = HSVColor.fromColor(badge.color);
    expect(purple.saturation, greaterThan(0));
    expect(purple.hue, allOf(greaterThan(240), lessThanOrEqualTo(330)));
  }
}

// A rendered Color cannot tell us whether it came from a literal or a
// ThemeExtension. Check for raw colors in the Events feature beside the
// paint assertion, without naming or prescribing the token or badge widget.
// no_operational_raw_color does not currently cover Constellation.
final class _RawEventColors extends RecursiveAstVisitor<void> {
  final usages = <String>[];

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.type.name.lexeme == 'Color') {
      usages.add(node.toSource());
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    // Without an explicit const/new, the unresolved parser can see a
    // constructor call as an invocation (e.g. Color.fromARGB(...)).
    final target = node.target;
    if ((target == null && node.methodName.name == 'Color') ||
        (target != null &&
            target.toSource().split('.').last == 'Color' &&
            const {
              'from',
              'fromARGB',
              'fromRGBO',
            }.contains(node.methodName.name))) {
      usages.add(node.toSource());
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'Colors' &&
        !(node.parent is PrefixedIdentifier &&
            (node.parent! as PrefixedIdentifier).identifier.name ==
                'transparent')) {
      usages.add(node.parent!.toSource());
    }
    super.visitSimpleIdentifier(node);
  }
}

void _expectNoRawEventColors() {
  final sources = Directory('lib/features/constellation/ui/dashboard/news')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'));
  expect(sources, isNotEmpty);
  for (final file in sources) {
    final raw = _RawEventColors();
    parseString(
      content: file.readAsStringSync(),
      path: file.path,
    ).unit.accept(raw);
    expect(
      raw.usages,
      isEmpty,
      reason: '${file.path} must use design-system colors',
    );
  }
}

void _semantics(
  FieldJourney field,
  Finder row,
  String open,
  String title, {
  required bool russian,
}) {
  final tester = field.tester;
  final closeLabel =
      '${russian ? 'Отметить прочитанным' : 'Mark as read'}: $title';
  expect(eventRowDismissSemantics(row, open), findsOneWidget);
  expect(eventRowDismissSemantics(row, closeLabel), findsOneWidget);
  for (final control in [
    tester.getSemantics(eventRowDismissSemantics(row, open)),
    tester.getSemantics(eventRowDismissSemantics(row, closeLabel)),
  ]) {
    expect(control.rect.isEmpty, isFalse);
    expect(control, isSemantics(isButton: true, hasTapAction: true));
  }
}

Future<void> _refresh(FieldJourney field) async {
  final before = field.server.fieldReads;
  final load = field.cubit.load();
  await field.app.until(
    'a new Field snapshot is requested',
    () => field.server.fieldReads > before,
  );
  await load;
  await field.app.settle(rounds: 3);
}

void main() {
  for (final (russian, theme) in [
    (true, ThemeMode.light),
    (false, ThemeMode.light),
    (false, ThemeMode.dark),
  ]) {
    final language = russian ? 'Russian' : 'English';
    final wire = _EventWire([_closure, _enough]);
    fieldTest(
      '$language ${theme.name} theme: event rows keep their titles and have type-specific badges and accessible controls',
      (field) async {
        await field.showOverview();
        Future<void> check(Finder surface) async {
          expect(_titles(surface), _previewTitles);
          for (final (i, title) in _previewTitles.indexed) {
            final row = eventRow(surface, title);
            final phone = eventRowsUsePhoneDismiss(field.tester);
            if (phone) {
              expect(
                inSurface(row, find.byIcon(Icons.close)),
                findsNothing,
              );
              await _reach(
                field,
                inSurface(row, find.text(title, findRichText: true)),
              );
            } else {
              final close = inSurface(row, find.byType(TenturaDismissButton));
              await _reach(field, close);
              final rect = field.tester.getRect(close);
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(1440));
            }
            _appearance(
              field,
              row,
              title,
              [null, Icons.check, Icons.volunteer_activism_outlined][i],
            );
            final label = (russian
                ? ['Новый запрос', 'Запрос закрыт', 'Достаточно помощи']
                : ['New request', 'Request closed', 'Enough help'])[i];
            _semantics(
              field,
              row,
              '$label · $title',
              title,
              russian: russian,
            );
          }
          if (russian) {
            expect(
              MediaQuery.textScalerOf(field.tester.element(surface)).scale(10),
              closeTo(13, .001),
            );
            await _dismissEventRow(
              field,
              eventRow(surface, _closed),
              _closed,
            );
            expect(_titles(surface), ['Bring seeds', _help]);
            await _press(field, find.text(_undo));
            expect(_titles(surface), _previewTitles);
            _appearance(
              field,
              eventRow(surface, _closed),
              _closed,
              Icons.check,
            );
          }
          expect(field.tester.takeException(), isNull);
        }

        final semantics = field.tester.ensureSemantics();
        try {
          await check(_preview);
          await check(await _openAll(field, russian: russian));
          _expectNoRawEventColors();
        } finally {
          semantics.dispose();
        }
      },
      before: wire.install,
      arrange: (server) => _arrange(server, requests: _requests.take(1)),
      locale: russian ? _ru : const Locale('en'),
      window: russian ? const Size(375, 667) : _wide,
      textScale: russian ? 1.3 : 1,
      theme: theme,
    );
  }

  fieldTest(
    'Phone: Delete marks only the focused event read without opening it',
    (field) async {
      await field.showOverview();
      final tester = field.tester;
      final row = eventRow(_preview, _closed);
      final title = _title(row, _closed);
      await _reach(field, title);
      Focus.of(tester.element(title)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await field.app.settle();
      expect(_titles(_preview), ['Bring seeds', _help]);
      await _press(field, find.text(_undo));
      expect(_titles(_preview), _previewTitles);
    },
    before: _EventWire([_closure, _enough]).install,
    arrange: (server) => _arrange(server, requests: _requests.take(1)),
    locale: _ru,
    window: const Size(375, 667),
  );

  fieldTest(
    'Field counts a Request once even with a Dashboard publication event',
    (field) async {
      await field.showOverview();
      _count(5);
      expect(_titles(await _openAll(field)), _fullTitles);
    },
    before: _EventWire([
      _transition('newRequest', 'request-1', 'Bring seeds'),
      _closure,
      _enough,
    ]).install,
    arrange: _arrange,
    locale: _ru,
    window: _wide,
  );

  fieldTest(
    'A hidden closed Request loses both transitions by beaconId, not event key',
    (field) async {
      await field.showOverview();
      _count(4);
      final full = await _openAll(field);
      expect(_titles(full).where((title) => title == _closed), hasLength(2));
      await replaceDashboardHides(field.app, {'closed-request'});
      expect(_titles(full), ['Bring seeds', _help]);
      await replaceDashboardHides(field.app, {});
      expect(_titles(full).where((title) => title == _closed), hasLength(2));
      await field.app.goBack();
      _count(4);
    },
    before: _EventWire([
      _closure,
      _transition('enoughHelp', 'closed-request', _closed),
      _enough,
    ]).install,
    arrange: (server) => _arrange(server, requests: _requests.take(1)),
    locale: _ru,
    window: const Size(375, 667),
  );

  final mixed = _EventWire([_closure, _enough]);
  fieldTest(
    'Events alternate types before filtering read rows and share one unread count',
    (field) async {
      await field.showOverview();
      expect(_titles(_preview), _previewTitles);
      _count(5);
      final full = await _openAll(field);
      expect(_titles(full), _fullTitles);
      await field.app.goBack();
      await _dismissEventRow(field, eventRow(_preview, _closed), _closed);
      expect(_titles(_preview), ['Bring seeds', _help, 'Move pots']);
      _count(4);
      await _press(field, find.text(_undo));
      await _dismissEventRow(
        field,
        eventRow(_preview, 'Bring seeds'),
        'Bring seeds',
      );
      expect(_titles(_preview), [_closed, _help, 'Move pots']);
      _count(4);
      expect(_titles(await _openAll(field)), [
        _closed,
        _help,
        'Move pots',
        'Plant bulbs',
      ]);
    },
    before: mixed.install,
    arrange: _arrange,
    locale: _ru,
    window: _wide,
  );

  final noClosure = _EventWire([_enough]);
  fieldTest(
    'an absent event type does not leave a gap in either list',
    (field) async {
      await field.showOverview();
      expect(_titles(_preview), ['Bring seeds', _help, 'Move pots']);
      expect(_titles(await _openAll(field)), [
        'Bring seeds',
        _help,
        'Move pots',
        'Plant bulbs',
      ]);
    },
    before: noClosure.install,
    arrange: _arrange,
    locale: _ru,
    window: _wide,
  );

  fieldTest(
    'Requests counts unread new Requests while Events counts all types',
    (field) async {
      await field.showOverview();
      final network = find.byType(DashboardNetwork);
      expect(inSurface(network, find.text('Новых: 3')), findsOneWidget);
      _count(5);
      await _dismissEventRow(field, eventRow(_preview, _help), _help);
      _count(4);
      expect(inSurface(network, find.text('Новых: 3')), findsOneWidget);
      await _dismissEventRow(
        field,
        eventRow(_preview, 'Bring seeds'),
        'Bring seeds',
      );
      _count(3);
      expect(inSurface(network, find.text('Новых: 2')), findsOneWidget);
    },
    before: mixed.install,
    arrange: _arrange,
    locale: _ru,
    window: _wide,
  );

  for (final fullPage in [false, true]) {
    final scope = fullPage ? 'All Events' : 'Overview Events';
    for (final dismissHelp in [false, true]) {
      for (final swipe in [false, true]) {
        final wire = _EventWire([
          _transition('enoughHelp', 'shared-request', _shared),
        ]);
        fieldTest(
          '$scope: ${swipe ? 'swiping' : 'using the cross on'} the ${dismissHelp ? 'enough-help' : 'new Request'} row leaves the other event for the same Request',
          (field) async {
            await field.showOverview();
            _count(2);
            final surface = fullPage ? await _openAll(field) : _preview;
            expect(_titles(surface), [_shared, _shared]);
            final newRow = _rows(surface).first;
            final helpRow = _rows(surface).last;
            _appearance(field, newRow, _shared, null);
            _appearance(
              field,
              helpRow,
              _shared,
              Icons.volunteer_activism_outlined,
            );
            final row = dismissHelp ? helpRow : newRow;
            if (swipe) {
              final title = _title(row, _shared);
              await _reach(field, title);
              await field.tester.drag(title, const Offset(-160, 0));
              await field.app.settle(rounds: 7);
            } else {
              await _dismissEventRow(field, row, _shared);
            }
            expect(_titles(surface), [_shared]);
            _appearance(
              field,
              _rows(surface).first,
              _shared,
              dismissHelp ? null : Icons.volunteer_activism_outlined,
            );
          },
          before: wire.install,
          arrange: (server) =>
              _arrange(server, requests: const [('shared-request', _shared)]),
          locale: _ru,
          window: _wide,
        );
      }
    }

    for (final (title, icon, refresh) in [
      (_closed, Icons.check, false),
      (_closed, Icons.check, true),
      (_help, Icons.volunteer_activism_outlined, false),
      (_help, Icons.volunteer_activism_outlined, true),
    ]) {
      fieldTest(
        '$scope: undo restores $title in place with its badge${refresh ? ' after a Field refresh' : ''}',
        (field) async {
          await field.showOverview();
          _count(5);
          final surface = fullPage ? await _openAll(field) : _preview;
          final original = fullPage ? _fullTitles : _previewTitles;
          expect(_titles(surface), original);
          await _dismissEventRow(field, eventRow(surface, title), title);
          final remaining = _fullTitles
              .where((item) => item != title)
              .take(fullPage ? 5 : 3)
              .toList();
          expect(_titles(surface), remaining);
          if (!fullPage) _count(4);
          if (refresh) {
            await _refresh(field);
            expect(_titles(surface), remaining);
          }
          await _press(field, find.text(_undo));
          expect(_titles(surface), original);
          _appearance(field, eventRow(surface, title), title, icon);
          if (fullPage) await field.app.goBack();
          _count(5);
        },
        before: mixed.install,
        arrange: _arrange,
        locale: _ru,
        window: _wide,
      );
    }

    for (final withArrival in [false, true]) {
      final wire = _EventWire([_closure, _enough]);
      fieldTest(
        '$scope: mark-all clears the entire queue and undo restores its order${withArrival ? ' without marking a newly arrived closure' : ''}',
        (field) async {
          await field.showOverview();
          _count(5);
          final surface = fullPage ? await _openAll(field) : _preview;
          expect(_titles(surface), fullPage ? _fullTitles : _previewTitles);
          await _press(field, inSurface(surface, find.byTooltip(_markAll)));
          expect(_titles(surface), isEmpty);
          expect(inSurface(surface, find.byTooltip(_markAll)), findsNothing);
          if (withArrival) {
            wire.events = [
              _transition(
                'closure',
                'late-request',
                _late,
                occurredAt: '2026-12-19T15:00:00Z',
              ),
              _closure,
              _enough,
            ];
            await _refresh(field);
            await field.app.until(
              'only the newly arrived closure is visible',
              () => _titles(surface).contains(_late),
            );
            expect(_titles(surface), [_late]);
            if (!fullPage) _count(1);
          }
          await _press(field, find.text(_undo));
          final restored = withArrival
              ? [
                  'Bring seeds',
                  _late,
                  _help,
                  'Move pots',
                  _closed,
                  'Plant bulbs',
                ]
              : _fullTitles;
          expect(_titles(surface), fullPage ? restored : restored.take(3));
          if (!fullPage) expect(_titles(await _openAll(field)), restored);
          await field.app.goBack();
          _count(restored.length);
        },
        before: wire.install,
        arrange: _arrange,
        locale: _ru,
        window: _wide,
      );
    }

    for (final (type, icon) in [
      ('closure', Icons.check),
      ('enoughHelp', Icons.volunteer_activism_outlined),
    ]) {
      // Neither transition's Request appears in the open snapshot. Both
      // belong to one Request; the unrelated publication must survive.
      final wire = _EventWire([
        _transition('closure', 'absent-request', _closed),
        _transition('enoughHelp', 'absent-request', _closed),
      ]);
      fieldTest(
        'Server event queue: $scope opening $type consumes both transitions without undo',
        (field) async {
          await field.showOverview();
          expect(
            inSurface(find.byType(DashboardNetwork), find.text(_closed)),
            findsNothing,
          );
          final surface = fullPage ? await _openAll(field) : _preview;
          expect(_titles(surface), ['Bring seeds', _closed, _closed]);
          final row = _rows(surface).at(type == 'closure' ? 1 : 2);
          expect(inSurface(row, find.byIcon(icon)), findsOneWidget);
          final traffic = DashboardTraffic(field.app);
          final nav = FakeAppNavigator();
          final get = GetIt.I
            ..pushNewScope()
            ..registerSingleton<AppNavigator>(nav);
          try {
            await _press(field, _title(row, _closed));
            expect(nav.named('openBeacon').map((intent) => intent.args['id']), [
              'absent-request',
            ]);
            traffic.expectCommands(['dashboardRequestOpen']);
            expect(
              argument(traffic.writes.single, 'beaconId'),
              'absent-request',
            );
            expect(_titles(surface), ['Bring seeds']);
            expect(find.text(_undo), findsNothing);
          } finally {
            await get.popScope();
          }
        },
        before: wire.install,
        arrange: (server) => _arrange(server, requests: _requests.take(1)),
        locale: _ru,
        window: _wide,
      );
    }
  }

  final legacy = _EventWire([
    _transition('closure', 'shared-request', _shared),
    _transition('enoughHelp', 'shared-request', _shared),
  ]);
  fieldTest(
    'a locally saved Request ID suppresses no server event after startup',
    (field) async {
      await field.showOverview();
      expect(_titles(_preview), ['Bring seeds', _shared, _shared]);
      _count(4);
      void check(Finder surface, {bool full = false}) {
        expect(_titles(surface), [
          'Bring seeds',
          _shared,
          _shared,
          if (full) _shared,
        ]);
        _appearance(field, _rows(surface).at(1), _shared, Icons.check);
        _appearance(
          field,
          _rows(surface).at(2),
          _shared,
          Icons.volunteer_activism_outlined,
        );
      }

      check(_preview);
      check(await _openAll(field), full: true);
    },
    before: (app) {
      legacy.install(app);
      app.restoreDevice = (path) async {
        final db = Database(
          const Env(),
          Logger('legacy dashboard marks'),
          NativeDatabase(File('$path/main_db.sqlite')),
        );
        try {
          await db.managers.settings.create(
            (row) => row(
              key: 'constellation:dashboard:read:v1:${accountA.id}',
              valueText: const Value('["shared-request"]'),
            ),
          );
        } finally {
          await db.close();
        }
      };
    },
    arrange: (server) => _arrange(
      server,
      requests: [_requests.first, ('shared-request', _shared)],
    ),
    locale: _ru,
    window: _wide,
  );

  fieldTest(
    'friends’ participation does not add rows or increase the Events count',
    (field) async {
      final activity = await field.tester.runAsync(
        () => GetIt.I<ConstellationActivityPort>().fetchActivity(
          beaconIds: [_requests.first.$1],
          replay: false,
        ),
      );
      expect(
        activity?.events.map((event) => (event.personId, event.beaconId)),
        [(maria.id, _requests.first.$1)],
      );
      await field.showOverview();
      expect(field.cubit.state.field?.requests.first.admittedHelpers?.total, 1);
      expect(_titles(_preview), _previewTitles);
      _count(5);
      expect(_titles(await _openAll(field)), _fullTitles);
    },
    before: (app) {
      mixed.install(app);
      const slot = '2026-12-19T12:00:00Z';
      app
          .peer
          .surroundings['constellationActivity'] = constellationActivityJson(
        asOf: slot,
        events: [
          constellationActivityEventJson(maria.id, _requests.first.$1, slot),
        ],
      );
    },
    arrange: (server) => _arrange(server, helpers: true),
    locale: _ru,
    window: _wide,
  );
}
