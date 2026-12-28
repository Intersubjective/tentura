import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/constellation_people.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_search_layout.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_person_search.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_store_fixture.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../../support/people_tags_widget_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';

/// #253: the list shows the map's people (not only Request authors), direct
/// contacts first, Posts as secondary rows, and a name search that filters
/// the list; on the map the search selects and centres a person.

const _ego = Profile(id: 'ego', displayName: 'Ego');
final _loadedAt = DateTime.utc(2026, 10, 22, 12);

final class _StubRepository implements ConstellationRepositoryPort {
  _StubRepository(this.field);

  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => field;
}

class _StubContextCubit extends Cubit<GraphPersonContextState>
    implements GraphPersonContextCubit {
  _StubContextCubit() : super(const GraphPersonContextState());

  @override
  Stream<LazyWriteNotice> get lazyWriteNotices => const Stream.empty();

  @override
  Future<void> retryTrust([GraphTrustRevert? revert]) async {}

  @override
  final void Function(Profile profile)? onProfilePatched = null;

  @override
  void selectProfile(Profile profile, {required bool intentional}) {}

  @override
  void dismiss() {}

  @override
  Future<void> trustSelected() async {}

  @override
  Future<void> untrustSelected() async {}

  @override
  void clearSelection() {}
}

/// Viewer trusts Quiet (nothing to show), Olga (one-way: a contact node) and
/// Ann (a Request and a Post); Bob is an indirect author through Ann.
ConstellationField _field() => ConstellationField(
  loadedAt: _loadedAt,
  context: '',
  peers: const [
    ConstellationPerson(id: 'quiet', displayName: 'Quiet Ёлкин'),
    ConstellationPerson(
      id: 'olga',
      displayName: 'Olga',
      visible: false,
      contactOnly: true,
    ),
    ConstellationPerson(id: 'ann', displayName: 'Ann', handle: 'annie'),
    ConstellationPerson(id: 'bob', displayName: 'Bob'),
  ],
  edges: const [
    ConstellationTrustEdgeEntity(src: 'ego', dst: 'quiet', tier: 1),
    ConstellationTrustEdgeEntity(src: 'ego', dst: 'olga', tier: 1),
    ConstellationTrustEdgeEntity(src: 'ego', dst: 'ann', tier: 1),
    ConstellationTrustEdgeEntity(src: 'ann', dst: 'bob', tier: 1),
  ],
  requests: const [
    ConstellationRequest(
      id: 'req-ann',
      authorId: 'ann',
      title: 'Tools',
      status: 0,
    ),
    ConstellationRequest(
      id: 'req-bob',
      authorId: 'bob',
      title: 'Ride',
      status: 0,
    ),
  ],
  posts: [
    ConstellationPost(
      id: 'post-ann',
      authorId: 'ann',
      rootExcerpt: 'Who has a ladder?',
      lastActivityAt: _loadedAt.subtract(const Duration(hours: 1)),
    ),
  ],
  directContactIds: const ['ann', 'olga', 'quiet'],
);

Future<ConstellationCubit> _loadCubit({ConstellationField? field}) async {
  final cubit = ConstellationCubit(
    case_: ConstellationStoreFixture(
      _StubRepository(field ?? _field()),
      accountId: 'ego',
    ).store,
    viewer: _ego,
  );
  await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
  cubit.updateLabelBudgetContext(
    viewport: const Size(1200, 900),
    textScaleFactor: 1,
  );
  return cubit;
}

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('en'),
  theme: TenturaTheme.light(),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: TenturaResponsiveScope(child: child),
);

Future<void> _pumpList(WidgetTester tester, ConstellationCubit cubit) async {
  await tester.binding.setSurfaceSize(const Size(1200, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpPeopleTagsWidget(
    _app(
      BlocProvider<ConstellationCubit>.value(
        value: cubit,
        child: const Scaffold(body: ConstellationTextView()),
      ),
    ),
  );
  cubit.setViewMode(ConstellationViewMode.text);
  await tester.pumpAndSettle();
}

Future<void> _pumpMap(
  WidgetTester tester,
  ConstellationCubit cubit, {
  Size size = const Size(1200, 900),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpPeopleTagsWidget(
    _app(
      MultiBlocProvider(
        providers: [
          BlocProvider<ConstellationCubit>.value(value: cubit),
          BlocProvider(
            create: (_) => constellationSelectionForFieldBodyTests(),
          ),
          BlocProvider<GraphPersonContextCubit>(
            create: (_) => _StubContextCubit(),
          ),
          BlocProvider<ScreenCubit>(
            create: (_) => ScreenCubit(FakeUiEffectPort()),
          ),
        ],
        child: Builder(
          builder: (context) => ConstellationFieldSearchLayout(
            child: Scaffold(
              appBar: TenturaTopBar.of(
                context,
                title: const SizedBox.shrink(),
                row: ConstellationAppBarRow(
                  legendExpanded: false,
                  onToggleLegend: () {},
                ),
              ),
              body: ConstellationBody(
                legendExpanded: false,
                onToggleLegend: () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Finder _personGroup(String id) =>
    find.byKey(Key('constellation.text.person.$id'));

void main() {
  testWidgets(
    'focusing List search after closing Field search keeps its semantics parent',
    (tester) async {
      // Web moves the DOM input when this parent changes, and the browser then
      // drops typing focus.
      final semantics = tester.ensureSemantics();
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpMap(tester, cubit, size: const Size(320, 568));
      await tester.pumpAndSettle();
      cubit.fieldSearch.open();
      await tester.pumpAndSettle();
      cubit.fieldSearch.close();
      await tester.pumpAndSettle();
      cubit.setViewMode(ConstellationViewMode.text);
      await tester.pumpAndSettle();
      final editor = find.descendant(
        of: find.byKey(const Key('constellation.text.search')),
        matching: find.byType(EditableText),
      );
      int parentId() => tester.getSemantics(editor).parent!.id;

      final before = parentId();
      await tester.tap(editor);
      await tester.pumpAndSettle();

      expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
      expect(parentId(), before);
      semantics.dispose();
    },
  );

  group('field people', () {
    test('are the map population: viewer first, then by name', () async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);

      final people = cubit.fieldPeople;

      expect(people.first.isViewer, isTrue);
      expect(people.skip(1).map((p) => p.id), ['ann', 'bob', 'olga', 'quiet']);
      expect(
        people.map((p) => p.id).toSet(),
        cubit.state.composition!.eligiblePersonIds,
      );
      final byId = {for (final p in people) p.id: p};
      expect(byId['quiet']!.isDirectContact, isTrue);
      expect(byId['olga']!.contactOnly, isTrue);
      expect(byId['bob']!.isDirectContact, isFalse);
    });

    test('name search ignores case and «ё», matches handles and every '
        'word', () {
      const person = ConstellationFieldPerson(
        id: 'q',
        name: 'Quiet Ёлкин',
        handle: 'quietly',
      );

      expect(constellationPersonMatches(person, ''), isTrue);
      expect(constellationPersonMatches(person, 'елкин'), isTrue);
      expect(constellationPersonMatches(person, 'QUIET ёл'), isTrue);
      expect(constellationPersonMatches(person, '@quietly'), isTrue);
      expect(constellationPersonMatches(person, 'quiet bob'), isFalse);
    });
  });

  group('list', () {
    testWidgets('lists everyone on the field, direct contacts first', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpList(tester, cubit);

      for (final id in ['ann', 'olga', 'quiet', 'bob']) {
        expect(_personGroup(id), findsOneWidget, reason: id);
      }
      final directHeader = tester.getTopLeft(
        find.byKey(const Key('constellation.text.section.direct')),
      );
      final othersHeader = tester.getTopLeft(
        find.byKey(const Key('constellation.text.section.others')),
      );
      expect(directHeader.dy, lessThan(othersHeader.dy));
      expect(
        tester.getTopLeft(_personGroup('quiet')).dy,
        lessThan(othersHeader.dy),
      );
      expect(
        tester.getTopLeft(_personGroup('bob')).dy,
        greaterThan(othersHeader.dy),
      );
    });

    testWidgets('a contact node says why nothing of theirs is shown', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpList(tester, cubit);

      expect(
        find.byKey(const Key('constellation.text.contact_only.olga')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('constellation.text.contact_only.quiet')),
        findsNothing,
      );
    });

    testWidgets('a Post is a secondary row that opens its preview', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpList(tester, cubit);

      final post = find.byKey(const Key('constellation.text.post.post-ann'));
      expect(
        find.descendant(of: _personGroup('ann'), matching: post),
        findsOneWidget,
      );
      await tester.tap(find.text('Who has a ladder?'));
      await tester.pumpAndSettle();
      expect(cubit.state.selectedRequestId, 'post-ann');
    });

    testWidgets('tapping a person selects them', (tester) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpList(tester, cubit);

      await tester.tap(
        find.byKey(const Key('constellation.text.person_row.quiet')),
      );
      await tester.pumpAndSettle();

      expect(cubit.state.selectedPersonId, 'quiet');
    });

    testWidgets(
      'a one-character List filter survives Map without focusing the match',
      (
        tester,
      ) async {
        final base = _field();
        final cubit = await _loadCubit(
          field: base.copyWith(
            peers: [
              ...base.peers,
              const ConstellationPerson(id: 'dan', displayName: 'Dan'),
            ],
            edges: [
              ...base.edges,
              const ConstellationTrustEdgeEntity(
                src: 'ego',
                dst: 'dan',
                tier: 1,
              ),
            ],
            directContactIds: [...base.directContactIds, 'dan'],
          ),
        );
        addTearDown(cubit.close);
        await _pumpMap(tester, cubit);
        cubit.setViewMode(ConstellationViewMode.text);
        await tester.pumpAndSettle();
        final graph = cubit.graphController;
        final before = (
          graph.viewportLocalToScene(Offset.zero),
          graph.cameraScale,
        );
        final search = find.byKey(const Key('constellation.text.search'));
        expect(_personGroup('ann'), findsOneWidget);
        await tester.enterText(search, 'D');
        await tester.pumpAndSettle();
        expect(_personGroup('dan'), findsOneWidget);
        expect(_personGroup('ann'), findsNothing);
        expect(
          find.byKey(const Key('constellation.field_search.short_query')),
          findsNothing,
        );
        expect(cubit.state.selectedPersonId, isNull);
        expect(cubit.state.selectedRequestId, isNull);
        expect((
          graph.viewportLocalToScene(Offset.zero),
          graph.cameraScale,
        ), before);

        await tester.tap(
          find.byKey(const Key('constellation.text.person_row.dan')),
        );
        await tester.pumpAndSettle();
        expect(cubit.state.selectedPersonId, 'dan');
        cubit.selectPerson(null);
        cubit.setViewMode(ConstellationViewMode.map);
        await tester.pumpAndSettle();
        expect(search, findsNothing);
        cubit.setViewMode(ConstellationViewMode.text);
        await tester.pumpAndSettle();
        expect(tester.widget<SearchBar>(search).controller!.text, 'D');
        expect(_personGroup('dan'), findsOneWidget);
        expect(_personGroup('ann'), findsNothing);
        expect(cubit.state.selectedPersonId, isNull);
        expect(cubit.state.selectedRequestId, isNull);
      },
    );

    testWidgets('the search filters people and says when nobody matches', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpList(tester, cubit);
      final search = find.descendant(
        of: find.byKey(const Key('constellation.text.search')),
        matching: find.byType(TextField),
      );

      const composing = TextEditingValue(
        text: 'елк',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      );
      await tester.showKeyboard(search);
      tester.testTextInput.updateEditingValue(composing);
      await tester.pumpAndSettle();
      expect(_personGroup('ann'), findsOneWidget);
      tester.testTextInput.updateEditingValue(
        composing.copyWith(composing: TextRange.empty),
      );
      await tester.pumpAndSettle();
      expect(_personGroup('quiet'), findsOneWidget);
      for (final id in ['ann', 'olga', 'bob']) {
        expect(_personGroup(id), findsNothing, reason: id);
      }

      await tester.enterText(search, 'nobody here');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('constellation.text.search.no_match')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('constellation.text.search.clear')),
      );
      await tester.pumpAndSettle();
      expect(_personGroup('bob'), findsOneWidget);
    });
  });

  group('map search', () {
    testWidgets('returns up to 200 matches and excludes the viewer', (
      tester,
    ) async {
      final cubit = await _loadCubit(
        field: ConstellationField(
          loadedAt: _loadedAt,
          context: '',
          peers: [
            for (var i = 0; i < 205; i++)
              ConstellationPerson(id: 'p$i', displayName: 'Person $i'),
          ],
          edges: [
            for (var i = 0; i < 205; i++)
              ConstellationTrustEdgeEntity(src: 'ego', dst: 'p$i', tier: 1),
          ],
          directContactIds: [for (var i = 0; i < 205; i++) 'p$i'],
        ),
      );
      addTearDown(cubit.close);
      expect(cubit.fieldPeople, hasLength(206));
      await tester.pumpPeopleTagsWidget(
        _app(
          BlocProvider<ConstellationCubit>.value(
            value: cubit,
            child: const ConstellationFieldSearchLayout(
              child: Scaffold(body: ConstellationPersonSearchButton()),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('constellation.app_bar.search')));
      await tester.pumpAndSettle();
      final people = find.byWidgetPredicate(
        (widget) => switch (widget.key) {
          ValueKey<String>(:final value) => value.startsWith(
            'constellation.search.person.',
          ),
          _ => false,
        },
      );
      final list = tester.widget<ListView>(
        find.ancestor(of: people.first, matching: find.byType(ListView)),
      );
      expect(list.childrenDelegate.estimatedChildCount, 200);
      expect(find.text('Person 0'), findsOneWidget);
      expect(
        find.byKey(const Key('constellation.search.person.ego')),
        findsNothing,
      );

      await tester.enterText(find.byType(TextField), 'Person 204');
      await tester.pumpAndSettle();
      expect(people, findsOneWidget);
      expect(
        find.descendant(of: people, matching: find.text('Person 204')),
        findsOneWidget,
      );
    });

    testWidgets(
      'focus centres the camera and keeps the person selected',
      (tester) async {
        final cubit = await _loadCubit();
        addTearDown(cubit.close);
        await _pumpMap(tester, cubit);
        final controller = cubit.graphController;
        final scale = controller.cameraScale;
        controller.jumpToPosition(const Offset(10000, 10000));
        final before = controller.viewportLocalToScene(Offset.zero);

        cubit.focusPerson('quiet', insets: EdgeInsets.zero);
        expect(cubit.state.selectedPersonId, 'quiet');
        expect(controller.viewportLocalToScene(Offset.zero), isNot(before));
        expect(controller.cameraScale, scale);
        await tester.pump(const Duration(seconds: 3));
        expect(cubit.state.selectedPersonId, 'quiet');
      },
    );

    testWidgets('a second focus moves the highlight to that person', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      cubit.focusPerson('quiet', insets: EdgeInsets.zero);
      await tester.pump(const Duration(seconds: 1));
      cubit.focusPerson('ann', insets: EdgeInsets.zero);
      await tester.pump(const Duration(seconds: 1));
      expect(cubit.state.selectedPersonId, 'ann');
      await tester.pump(const Duration(seconds: 2));
      expect(cubit.state.selectedPersonId, 'ann');
    });

    testWidgets('manual selection survives the old focus deadline', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      cubit.focusPerson('quiet', insets: EdgeInsets.zero);
      await tester.pump(const Duration(seconds: 1));
      cubit.selectPerson('quiet');
      await tester.pump(const Duration(seconds: 2));
      expect(cubit.state.selectedPersonId, 'quiet');
    });

    testWidgets('closing during focus cancels the pending highlight', (
      tester,
    ) async {
      final cubit = await _loadCubit();
      cubit.focusPerson('quiet', insets: EdgeInsets.zero);
      await cubit.close();
      await tester.pump(const Duration(seconds: 2));
      expect(cubit.isClosed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('choosing a person selects them', (tester) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpMap(tester, cubit);

      await tester.tap(find.byKey(const Key('constellation.app_bar.search')));
      await tester.pumpAndSettle();
      const composing = TextEditingValue(
        text: 'qui',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      );
      await tester.showKeyboard(find.byType(TextField).last);
      tester.testTextInput.updateEditingValue(composing);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('constellation.search.person.ann')),
        findsOneWidget,
      );
      tester.testTextInput.updateEditingValue(
        composing.copyWith(composing: TextRange.empty),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('constellation.search.person.ann')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const Key('constellation.search.person.quiet')),
      );
      await tester.pumpAndSettle();

      expect(cubit.state.selectedPersonId, 'quiet');
      await tester.pump(const Duration(seconds: 3));
      expect(
        cubit.state.selectedPersonId,
        'quiet',
        reason: 'A person opened from a result stays until they are left',
      );
    });

    testWidgets('the search button is on the map only', (tester) async {
      final cubit = await _loadCubit();
      addTearDown(cubit.close);
      await _pumpMap(tester, cubit);
      final button = find.byKey(const Key('constellation.app_bar.search'));

      expect(button.hitTestable(), findsOneWidget);
      cubit.setViewMode(ConstellationViewMode.text);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsNothing);
    });
  });
}
