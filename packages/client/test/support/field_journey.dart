// Drives the Field of the whole production app: search, previews, filters and
// window sizes. Only HTTP, the realtime source and the platform are faked.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_filters.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart'
    show AuthCubit, BlocProvider, MultiBlocProvider;
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/test_ids.dart';

import 'a11y_spoken.dart';
import 'field_search_view.dart';
import 'field_search_wire.dart';
import 'keyboard_focus.dart';
import 'statement_app_harness.dart';
import 'statement_copy.dart';

enum FieldItem { person, request, post }

/// Everything of the camera that a person would notice.
typedef FieldCamera = ({Offset topLeft, double zoom});

Finder searchRow(FieldItem kind, String id) =>
    find.byKey(Key('$fieldSearchRowPrefix${kind.name}.$id'));

Finder mapNode(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

/// The dashed ring of an item that is on the map only for now.
Finder dashedOutline(String id) =>
    find.byKey(TestIds.key(TestIds.constellationTemporaryOutline(id)));

Finder previewOf(FieldItem kind) => switch (kind) {
  FieldItem.person => find.byKey(
    TestIds.key(TestIds.graphPersonContextPanel),
  ),
  FieldItem.request => find.byKey(const Key('constellation.request_preview')),
  FieldItem.post => find.byKey(const Key('constellation.post_preview')),
};

/// Declares a test on the Field route of the production app of [accountA].
/// [before] prepares what the app reads while it signs in.
void fieldTest(
  String description,
  Future<void> Function(FieldJourney field) body, {
  required void Function(FieldSearchServer server) arrange,
  Locale locale = const Locale('en'),
  Size window = tallPhone,
  ThemeMode theme = ThemeMode.light,
  bool startInOverview = false,
  double textScale = 1,
  String path = kPathConstellation,
  void Function(StatementApp app)? before,
  // Exercise the full Field at the specified width, without the shell's rail.
  bool standaloneField = false,
}) => statementTest(description, arrange: before, (tester, app) async {
  // Layout slices wait for an idle frame, which a paused fake clock never has.
  final strategy = tester.binding.schedulingStrategy;
  tester.binding.schedulingStrategy =
      ({required priority, required scheduler}) => true;
  addTearDown(() => tester.binding.schedulingStrategy = strategy);
  tester.view.physicalSize = window;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final field = FieldJourney._(tester, app);
  arrange(field.server);
  try {
    await app.valueOf(() async {
      await GetIt.I<SettingsCubit>().setThemeMode(theme);
      return null;
    });
    if (standaloneField) {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (_, child) => MultiBlocProvider(
            providers: [
              BlocProvider.value(value: GetIt.I<AuthCubit>()),
              BlocProvider.value(value: GetIt.I<SettingsCubit>()),
              BlocProvider.value(value: GetIt.I<ProfileCubit>()),
              BlocProvider(create: (_) => HomeTabReselectCubit()),
            ],
            child: TenturaResponsiveScope(child: child!),
          ),
          home: Builder(builder: const ConstellationScreen().wrappedRoute),
        ),
      );
    } else {
      await app.openAt(path, locale: locale);
    }
    if (path == kPathConstellation) {
      await field._loaded(startInOverview: startInOverview);
    }
    await body(field);
  } finally {
    // A request without an answer would keep the app from shutting down.
    field.server.releaseAll();
  }
});

class FieldJourney {
  FieldJourney._(this.tester, this.app) : server = FieldSearchServer(app.peer);

  final WidgetTester tester;
  final StatementApp app;
  final FieldSearchServer server;

  /// Kept from the start: a layout may take the map away for a while.
  late final ConstellationCubit cubit;
  late final ConstellationTagLensCubit tags;

  Future<void> _loaded({required bool startInOverview}) async {
    final bar = find.byType(ConstellationAppBarRow);
    await app.until('the Field is on screen', () => bar.evaluate().isNotEmpty);
    cubit = tester.element(bar).read<ConstellationCubit>();
    tags = tester.element(bar).read<ConstellationTagLensCubit>();
    if (!startInOverview && !isMap) {
      await tester.tap(
        find.descendant(
          of: bar,
          matching: find.byKey(
            TestIds.key(TestIds.constellationAppBarViewModeMap),
          ),
        ),
      );
      await app.settle();
    }
    await app.until(
      'the Field is loaded',
      () =>
          cubit.state.field != null &&
          (startInOverview ? find.byType(FieldOverview) : mapNode(accountA.id))
              .evaluate()
              .isNotEmpty,
    );
    await app.settle();
    cubit.dismissFieldHoldHint();
    await app.settle();
  }

  // ---------------------------------------------------------------- views

  bool get isMap => cubit.state.viewMode == ConstellationViewMode.map;

  Future<void> showOverview() async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('constellation.app_bar.view_mode')),
        matching: find.byKey(
          TestIds.key(TestIds.constellationAppBarViewModeOverview),
        ),
      ),
    );
    await app.settle();
    expect(isMap, isFalse);
  }

  Future<void> resize(Size window) async {
    tester.view.physicalSize = window;
    await app.settle();
  }

  FieldCamera get camera {
    final graph = cubit.graphController;
    return (
      topLeft: graph.viewportLocalToScene(Offset.zero),
      zoom: graph.cameraScale,
    );
  }

  void expectCamera(FieldCamera expected) {
    expect(camera.zoom, closeTo(expected.zoom, 0.001), reason: 'The zoom');
    expect(
      (camera.topLeft - expected.topLeft).distance,
      lessThan(1),
      reason: 'The camera moved from $expected to $camera',
    );
  }

  /// Moves the camera to an empty corner of the map.
  Future<void> lookAway() async {
    cubit.graphController.jumpToPosition(const Offset(14000, 14000));
    await app.settle();
    expect(mapNode(alex.id).hitTestable(), findsNothing);
  }

  // --------------------------------------------------------------- search

  static final _input = find.byType(EditableText);

  String? get query {
    final inputs = tester.widgetList<EditableText>(_input.hitTestable());
    return inputs.isEmpty ? null : inputs.last.controller.text;
  }

  bool get showsResults => anySearchRow.hitTestable().evaluate().isNotEmpty;

  /// Opens the search with whatever the current view offers for it.
  Future<void> openSearch() async {
    final button = find
        .byKey(const Key('constellation.app_bar.search'))
        .hitTestable();
    final entry = button.evaluate().isNotEmpty
        ? button
        : _input.hitTestable().first;
    await tester.tap(entry);
    await app.until(
      'the search opens',
      () => _input.hitTestable().evaluate().isNotEmpty,
    );
    await app.settle();
  }

  /// Opens the search, types [query] and waits for its answer.
  Future<void> search(String query) async {
    await openSearch();
    final before = server.callsWith(query).length;
    await tester.enterText(_input.hitTestable().last, query);
    await app.until(
      'the server is asked for "$query"',
      () => server.callsWith(query).length > before,
    );
    await app.settle();
  }

  /// Scrolls [target] into reach. The results build their rows on demand.
  Future<void> bring(Finder target) async {
    if (target.evaluate().isEmpty) {
      final position = Scrollable.of(
        tester.element(anySearchRow.first),
      ).position..jumpTo(0);
      await app.settle(rounds: 1);
      while (target.evaluate().isEmpty &&
          position.pixels < position.maxScrollExtent) {
        position.jumpTo(
          (position.pixels + 300).clamp(0, position.maxScrollExtent),
        );
        await app.settle(rounds: 1);
      }
    }
    if (target.hitTestable().evaluate().isEmpty) {
      expect(target, findsOneWidget);
      await tester.ensureVisible(target);
      await app.settle(rounds: 2);
    }
    expect(target.hitTestable(), findsOneWidget);
  }

  Future<void> pick(FieldItem kind, String id) async {
    await bring(searchRow(kind, id));
    await tester.tap(searchRow(kind, id));
    await _previewOpens(kind);
  }

  Future<void> tapNode(FieldItem kind, String id) async {
    await tester.tap(mapNode(id).hitTestable());
    await _previewOpens(kind);
  }

  Future<void> _previewOpens(FieldItem kind) async {
    await app.until(
      'the ${kind.name} preview opens',
      () => shows(kind),
    );
    await app.settle();
  }

  bool shows(FieldItem kind) =>
      previewOf(kind).hitTestable().evaluate().isNotEmpty;

  bool get showsPreview => FieldItem.values.any(shows);

  Future<void> closePreview(FieldItem kind) async {
    final close = find
        .descendant(of: previewOf(kind), matching: find.byIcon(Icons.close))
        .first;
    await tester.ensureVisible(close);
    await app.settle(rounds: 1);
    await tester.tap(close);
    await app.settle();
    expect(shows(kind), isFalse);
  }

  /// Leaves the preview and the search with the system's Back.
  Future<void> backToField() async {
    for (var i = 0; i < 3 && (showsPreview || showsResults); i++) {
      await app.goBack();
    }
    expectOnlyField();
  }

  /// Neither a preview nor a search is left over the Field.
  void expectOnlyField() {
    expect(app.address, kPathConstellation);
    expect(showsPreview, isFalse, reason: 'No preview');
    expect(showsResults, isFalse, reason: 'No results');
    if (isMap) {
      expect(
        find.byKey(const Key('constellation.app_bar.search')).hitTestable(),
        findsOneWidget,
        reason: 'The Field is in reach',
      );
    }
  }

  /// The contacts of the account change, and this device is told so.
  Future<void> relationshipsBecome(Map<String, String> contacts) async {
    server.contacts = contacts;
    final before = server.fieldReads;
    app.realtime.emitChange(
      RealtimeEntityChange(
        kind: RealtimeEntityKind.constellationField,
        aggregateId: accountA.id,
        actorUserId: accountA.id,
        operation: RealtimeOperation.update,
        source: RealtimeChangeSource.serverInvalidation,
      ),
    );
    // Two reads of the Field are two seconds apart by the clock on the wall.
    for (var i = 0; i < 600 && server.fieldReads == before; i++) {
      await app.settle(rounds: 1);
    }
    expect(server.fieldReads, greaterThan(before));
    await app.settle();
  }

  // ------------------------------------------------------------- controls

  /// The controls that are announced as a button called exactly [name].
  List<SemanticsNode> buttons(String name) => find.semantics
      .byPredicate(
        (node) =>
            !node.isMergedIntoParent &&
            node.getSemanticsData().flagsCollection.isButton &&
            spokenTextOf(
              node,
            ).split('\n').every((line) => line.trim() == name),
      )
      .evaluate()
      .toList();

  /// Scrolls the button [name] into view and reports where it is.
  Future<Rect> button(String name) async {
    final label = find.byWidgetPredicate(
      (widget) => switch (widget) {
        RichText(:final text) =>
          text.toPlainText(includePlaceholders: false).trim() == name,
        Tooltip(:final message) => message == name,
        Icon(:final semanticLabel) => semanticLabel == name,
        Semantics(:final properties) => properties.label == name,
        _ => false,
      },
      description: 'the button "$name"',
    );
    expect(label, findsWidgets);
    await tester.ensureVisible(label.first);
    await app.settle(rounds: 2);
    expect(buttons(name), hasLength(1), reason: 'One button is called "$name"');
    return semanticsRect(buttons(name).single);
  }

  Future<void> press(String name) async {
    await tester.tapAt((await button(name)).center);
    await app.settle();
  }

  /// The names of the controls inside [surface], in reading order.
  List<String> actionsIn(Finder surface) => [
    for (final element
        in find
            .descendant(
              of: surface,
              matching: find.byWidgetPredicate(
                (widget) => widget is ButtonStyleButton || widget is IconButton,
              ),
            )
            .evaluate())
      {
        if (element.widget case IconButton(:final tooltip?)) tooltip,
        ...textsWithin(find.byElementPredicate((e) => e == element)),
        for (final icon
            in find
                .descendant(
                  of: find.byElementPredicate((e) => e == element),
                  matching: find.byType(Icon),
                )
                .evaluate())
          ?(icon.widget as Icon).semanticLabel,
      }.join(' '),
  ];

  bool hasFocus(Finder target) =>
      ownsPrimaryFocus(target) || labelHasPrimaryFocus(target);

  Future<void> pressKey(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await app.settle();
  }

  Future<void> tabTo(Finder target) async {
    for (var stop = 0; stop < 40; stop++) {
      if (hasFocus(target)) return;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await app.settle(rounds: 1);
    }
    fail('Tab never reaches $target');
  }

  // -------------------------------------------------------------- filters

  Finder filter(String name) => find.byKey(Key('constellation.filter.$name'));

  /// Opens the filter sheet from the wide bar.
  Future<void> openFilters() async {
    await tester.tap(find.byKey(const Key('constellation.app_bar.filters')));
    await app.until(
      'the filters open',
      () => filter('location.any').evaluate().isNotEmpty,
    );
    await app.settle();
  }

  Future<void> choose(Finder option) async {
    await tester.ensureVisible(option);
    await app.settle(rounds: 1);
    await tester.tap(option);
    await app.settle();
  }

  /// The filters in force and the saved places of the map.
  List<String> get arrangement => [
    cubit.state.filterLocation.name,
    switch (cubit.state.filterTiming) {
      TimingFilterAny() => 'any time',
      TimingFilterUndated() => 'undated',
      TimingFilterWithinDays(:final days) => 'due in $days days',
    },
    switch (cubit.state.filterActivityRecency) {
      ActivityRecencyFilterAny() => 'any activity',
      ActivityRecencyFilterWithinDays(:final days) => 'active in $days days',
    },
    'undated included: ${cubit.state.filterIncludeUnspecified}',
    '${cubit.state.membershipFilters.toFixtureMap()}',
    'tags: ${tags.state.selectedOwn}',
    for (final anchor in [...?cubit.state.confirmedProjection?.anchors])
      '${anchor.target.mapKey} at ${anchor.position.xUnits}, ${anchor.position.yUnits}',
  ];

  /// Writes that pin, hide or arrange something on the Field.
  List<String> get fieldWrites => [
    for (final write in server.mutations)
      if (write.startsWith(RegExp('field|constellation')) &&
          write != 'constellationAcknowledgeNew')
        write,
  ];
}

/// Where [node] is on the screen.
Rect semanticsRect(SemanticsNode node) {
  var rect = node.rect;
  for (SemanticsNode? at = node; at != null; at = at.parent) {
    if (at.transform case final transform?) {
      rect = MatrixUtils.transformRect(transform, rect);
    }
  }
  return rect;
}

/// What [root] draws, as text and icons, whoever it belongs to.
List<String> drawnIn(Finder root) => [
  for (final element
      in find
          .descendant(
            of: root,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is RichText ||
                  widget is Icon ||
                  widget is DecoratedBox ||
                  widget is CustomPaint,
            ),
          )
          .evaluate())
    switch (element.widget) {
      RichText(:final text) => 'text ${text.toPlainText()}',
      Icon(:final icon, :final color) => 'icon ${icon?.codePoint} $color',
      DecoratedBox(:final decoration) => 'box $decoration',
      final other => '${other.runtimeType}',
    },
];

/// Copy on the topmost route, for failure messages and absence checks.
String get onScreen => [...textsOnTopRoute(), ...spokenNodes()].join('\n');
