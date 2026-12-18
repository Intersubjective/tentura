import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/graph/domain/entity/graph_mode.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_cubit.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';

import 'scene_layout_test_support.dart';
import 'package:tentura/features/graph/ui/widget/adaptive_context_overlay.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/phantoms/domain/entity/person_note.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/other_profile_availability_line.dart';

import '../../ui/effect/fake_ui_effect_port.dart';
import '../../support/avatar_rating_paints.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/person_reach_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/profile_reach_wire.dart';
import '../constellation/fixtures/constellation_arrange_harness.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';

final class _PanelField implements ConstellationRepositoryPort {
  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => constellationReferenceField(egoRequestCount: 0).copyWith(
    phantoms: [
      Phantom(
        id: 'private',
        displayName: 'Orchard neighbour',
        hasPrivateAvatar: false,
        ownTagIds: const [],
        inviteState: PhantomInviteState.none,
        createdAt: DateTime.utc(2026, 10, 25),
      ),
    ],
  );
}

final class _PanelNotes implements PersonNoteRepositoryPort {
  final saved = <String, String>{};

  @override
  Future<List<PersonNoteSection>> read(PersonNoteSubject subject) async => [
    (body: saved[subject.id] ?? '', mergedFrom: null),
  ];

  @override
  Future<void> save(PersonNoteSubject subject, String body) async {
    saved[subject.id] = body;
  }

  @override
  Future<List<PersonNoteSubject>> search(String query) async => const [];
}

class _StubGraphCubit extends Cubit<GraphState> implements GraphCubit {
  _StubGraphCubit({
    required GraphState initial,
    this.canPageMoreFor = const {},
  }) : super(initial);

  final Map<String, bool> canPageMoreFor;
  int expandCalls = 0;

  @override
  final bool genealogyMode = false;

  @override
  final String? forwardsGraphBeaconId = null;

  @override
  GraphMode get mode => GraphMode.trust;

  @override
  final graphController = testGraphController();

  @override
  bool canPageMore(String id) => canPageMoreFor[id] ?? false;

  @override
  Future<void> expandNode(NodeDetails node) async {
    expandCalls += 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _StubContextCubit extends Cubit<GraphPersonContextState>
    implements GraphPersonContextCubit {
  @override
  Stream<LazyWriteNotice> get lazyWriteNotices => const Stream.empty();

  @override
  Future<void> retryTrust([GraphTrustRevert? revert]) async {}

  _StubContextCubit([GraphPersonContextState? initial])
    : super(initial ?? const GraphPersonContextState());

  int trustCalls = 0;
  int untrustCalls = 0;
  int dismissCalls = 0;

  @override
  final void Function(Profile profile)? onProfilePatched = null;

  @override
  void selectProfile(Profile profile, {required bool intentional}) {}

  @override
  void dismiss() => dismissCalls += 1;

  @override
  Future<void> trustSelected() async => trustCalls += 1;

  @override
  Future<void> untrustSelected() async => untrustCalls += 1;

  @override
  void clearSelection() {}
}

Future<void> _pumpPanel(
  WidgetTester tester, {
  required Profile profile,
  required GraphState graphState,
  required _StubGraphCubit graphCubit,
  GraphPersonContextCubit? contextCubit,
  FakeUiEffectPort? effects,
  Size size = const Size(900, 600),
  int? hiddenNeighborCount,
  bool? isLoading,
  bool? canPageMore,
  VoidCallback? onExpand,
  bool inCompactOverlay = false,
  double? mapStackHeight,
  Widget? footer,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final ctx =
      contextCubit ??
      _StubContextCubit(
        GraphPersonContextState(
          selectedProfile: profile,
          hasLoadedAuthoritativeProfile: true,
        ),
      );
  final fx = effects ?? FakeUiEffectPort();
  if (ctx is _StubContextCubit) addTearDown(ctx.close);
  addTearDown(graphCubit.close);

  final focusedNode = UserNode(user: profile);
  final hidden =
      hiddenNeighborCount ??
      graphState.hiddenNeighborCounts[focusedNode.id] ??
      0;
  final pageMore = canPageMore ?? graphCubit.canPageMore(focusedNode.id);
  final expand =
      onExpand ??
      () {
        unawaited(graphCubit.expandNode(focusedNode));
      };

  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: textScaler),
        child: TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<GraphPersonContextCubit>.value(value: ctx),
              BlocProvider<ScreenCubit>(create: (_) => ScreenCubit(fx)),
            ],
            child: Builder(
              builder: (context) {
                final panel = GraphPersonContextPanel(
                  profile: profile,
                  footer: footer,
                  focusedNode: focusedNode,
                  hiddenNeighborCount: hidden,
                  isLoading: isLoading ?? graphState.isLoading,
                  canPageMore: pageMore,
                  onExpand: pageMore && hidden > 0 ? expand : null,
                );
                return Scaffold(
                  body: inCompactOverlay
                      ? Stack(
                          children: [
                            AdaptiveContextOverlay(
                              compactDetents: mapStackHeight != null,
                              mapStackHeight: mapStackHeight,
                              child: panel,
                            ),
                          ],
                        )
                      : panel,
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

bool _focusAncestorHasKey(WidgetTester tester, Key key) {
  final focusedContext = tester.binding.focusManager.primaryFocus?.context;
  if (focusedContext == null) {
    return false;
  }
  var found = false;
  focusedContext.visitAncestorElements((element) {
    if (element.widget.key == key) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

Future<void> _tabToNextFocus(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.pump();
}

void main() {
  group('Direct profile access from the person panel', () {
    for (final (size, locale) in const [
      (kPhoneSurface, Locale('ru')),
      (Size(1280, 800), Locale('en')),
    ]) {
      testWidgets(
        'avatar and View profile reach the same person alongside notes, trust, pin and private entry controls at ${size.width} in $locale',
        (tester) async {
          final navigator = registerFakeAppNavigator();
          final notes = _PanelNotes();
          GetIt.I.registerSingleton<PersonNoteRepositoryPort>(notes);
          addTearDown(() => GetIt.I.unregister<PersonNoteRepositoryPort>());
          final strings = lookupL10n(locale);
          final harness = await arrangeHarness(
            initial: {},
            fieldRepository: _PanelField(),
          );
          final cubit = harness.cubit;
          const profile = Profile(id: 'am', displayName: 'Alex');
          final context = _StubContextCubit(
            const GraphPersonContextState(selectedProfile: profile),
          );
          addTearDown(context.close);
          final effects = await pumpConstellationBody(
            tester,
            cubit,
            graphPersonContext: context,
            size: size,
            locale: locale,
            disableAnimations: true,
          );
          final panel = find.byKey(
            TestIds.key(TestIds.graphPersonContextPanel),
          );
          Finder inside(Finder target) =>
              find.descendant(of: panel, matching: target);
          Future<void> press(Finder action) async {
            await tester.ensureVisible(action);
            await tester.pumpAndSettle();
            await tester.tap(action.hitTestable());
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }

          cubit.selectPerson(profile.id);
          await tester.pumpAndSettle();
          expect(panel, findsOneWidget);
          final block = inside(find.byType(PersonNotesBlock));
          expect(tester.widget<PersonNotesBlock>(block).subject.id, profile.id);
          final editor = find.descendant(
            of: block,
            matching: find.byType(EditableText),
          );
          await tester.ensureVisible(editor);
          await tester.enterText(editor, 'orchard');
          await tester.pumpAndSettle();
          await press(
            find.descendant(of: block, matching: find.text(strings.buttonSave)),
          );
          expect(notes.saved, {profile.id: 'orchard'});
          await press(
            inside(find.byKey(TestIds.key(TestIds.constellationPinTarget))),
          );
          expect(
            inside(find.byKey(TestIds.key(TestIds.constellationUnpinTarget))),
            findsOneWidget,
          );
          await press(find.byKey(TestIds.key(TestIds.graphPersonContextTrust)));
          expect(context.trustCalls, 1);
          // The existing View profile button uses the screen navigation effect;
          // Field shortcuts can also address the same profile via AppNavigator.
          List<String> destinations() => [
            for (final call in navigator.named('openProfile'))
              '$kPathProfileView/${call.args['id']}',
            for (final push in effects.emitted.whereType<NavigatePush>())
              push.path,
          ];
          const path = '$kPathProfileView/am';
          await press(
            find.byKey(TestIds.key(TestIds.graphPersonContextViewProfile)),
          );
          expect(destinations(), [path]);
          cubit.selectPhantom('private');
          await tester.pumpAndSettle();
          final phantom = find.byType(PhantomContextPanel);
          expect(phantom, findsOneWidget);
          await press(
            find.descendant(
              of: phantom,
              matching: find.text(strings.renameContactMenuItem),
            ),
          );
          expect(
            find.byWidgetPredicate(
              (w) =>
                  w is EditableText && w.controller.text == 'Orchard neighbour',
            ),
            findsOneWidget,
          );
          await press(find.text(strings.buttonCancel));
          cubit.selectPerson(profile.id);
          await tester.pumpAndSettle();
          expect(phantom, findsNothing);
          expect(inside(find.text('orchard')), findsOneWidget);
          await press(inside(avatarFor(profile.id)));
          expect(destinations(), [
            path,
            path,
          ], reason: 'The header avatar opens the selected profile directly');
        },
      );
    }
  });

  group('Reach text on the graph panel', () {
    for (final example in reachExamples) {
      testWidgets('describes ${example.description} after loading the profile', (
        tester,
      ) async {
        final graphCubit = _StubGraphCubit(
          initial: const GraphState(
            me: Profile(id: 'U-me', displayName: 'Me'),
            focus: 'U-peer',
          ),
        );
        const locale = Locale('ru');
        final preview = Profile(id: example.profile.id, displayName: 'Preview');
        final context = await loadGraphReachProfile(
          tester,
          viewerId: 'U-me',
          preview: preview,
          profile: example.profile,
        );
        await _pumpPanel(
          tester,
          profile: preview,
          graphState: graphCubit.state,
          graphCubit: graphCubit,
          contextCubit: context,
          size: kPhoneSurface,
          locale: locale,
          textScaler: const TextScaler.linear(1.3),
        );

        final l10n = lookupL10n(locale);
        expect(tester.takeException(), isNull);
        Finder inPanel(Finder matching) => find.descendant(
          of: find.byType(GraphPersonContextPanel),
          matching: matching,
        );
        expect(inPanel(find.text(example.profile.displayName)), findsOneWidget);
        final label = inPanel(find.text(example.text));
        expect(inPanel(find.byIcon(Icons.info_outline)), findsNothing);
        expect(inPanel(find.byIcon(Icons.info)), findsNothing);
        expect(
          (
            label.evaluate().length,
            inPanel(find.byIcon(example.icon)).evaluate().length,
            inPanel(find.byIcon(Icons.visibility_outlined)).evaluate().length,
            inPanel(
              find.byIcon(Icons.visibility_off_outlined),
            ).evaluate().length,
            inPanel(find.byTooltip(l10n.graphLegendEyeOpen)).evaluate().length,
            inPanel(
              find.byTooltip(l10n.graphLegendEyeClosed),
            ).evaluate().length,
          ),
          (1, 1, 0, 0, 0, 0),
          reason:
              'Expected "${example.text}" with its link icon and no eye tooltip',
        );
        if (example.text != reachExamples.first.text) {
          expectReachTextToWrapInFull(tester, label, example.text);
        }
      });
    }
  });

  group('GraphPersonContextPanel', () {
    testWidgets('person context shows an avatar without rating marks', (
      tester,
    ) async {
      const profile = mutuallyTrustedRatedProfile;
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'Umutual000001',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );
      final avatar = avatarFor(profile.id);
      expect(avatar, findsOneWidget);
      expect(avatarRatingPaints(tester, avatar), isEmpty);
    });

    testWidgets(
      'mutual MR without outgoing trust: Send, profile, expand, Trust',
      (
        tester,
      ) async {
        const profile = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          score: 1,
          rScore: 1,
        );
        final graphCubit = _StubGraphCubit(
          initial: const GraphState(
            me: Profile(id: 'U-me', displayName: 'Me'),
            focus: 'U-peer',
            hiddenNeighborCounts: {'U-peer': 3},
          ),
          canPageMoreFor: {'U-peer': true},
        );
        await _pumpPanel(
          tester,
          profile: profile,
          graphState: graphCubit.state,
          graphCubit: graphCubit,
        );

        final l10n = lookupL10n(const Locale('en'));
        expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
        expect(find.text(l10n.profile), findsOneWidget);
        expect(find.text(l10n.graphShowMoreConnections(3)), findsOneWidget);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
      },
    );

    testWidgets('viewer-only with outgoing trust: reason, no options', (
      tester,
    ) async {
      const profile = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        myVote: 1,
        score: 1,
      );
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );

      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.profileRequestUnavailable), findsOneWidget);
      // #679: the forward screen is fully disabled while they cannot see you.
      expect(find.text(l10n.profileRequestOptions), findsNothing);
      expect(
        find.byKey(TestIds.key(TestIds.graphPersonContextRequestOptions)),
        findsNothing,
      );
      expect(find.byTooltip(l10n.trustThisUser), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('subject-only: Trust primary + Request options', (
      tester,
    ) async {
      const profile = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        rScore: 1,
      );
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );

      final l10n = lookupL10n(const Locale('en'));
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
      expect(find.text(l10n.profileRequestOptions), findsOneWidget);
    });

    testWidgets('neither visibility: Trust primary, no dead-end options', (
      tester,
    ) async {
      const profile = Profile(id: 'U-peer', displayName: 'Peer');
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );

      final l10n = lookupL10n(const Locale('en'));
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
      expect(find.text(l10n.profileRequestUnavailable), findsNothing);
      expect(find.text(l10n.profile), findsOneWidget);
    });

    testWidgets('Reach text and trust icons share a leading column', (
      tester,
    ) async {
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: const Profile(id: 'U-peer', displayName: 'Peer'),
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );
      final reach = find.byIcon(Icons.link_off);
      final person = find.byIcon(Icons.person_outline);
      expect(reach, findsOneWidget);
      expect(person, findsWidgets);
      final reachColumn = tester.getRect(
        find.ancestor(of: reach, matching: find.byType(SizedBox)).first,
      );
      final trustColumn = tester.getRect(
        find.ancestor(of: person.first, matching: find.byType(SizedBox)).first,
      );
      expect(reachColumn.left, trustColumn.left);
      expect(reachColumn.width, trustColumn.width);
      expect(tester.getRect(reach).left, tester.getRect(person.first).left);
    });

    testWidgets('trust toggle: on trusts, off asks to confirm first', (
      tester,
    ) async {
      final contextCubit = _StubContextCubit();
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: const Profile(id: 'U-peer', displayName: 'Peer'),
        graphState: graphCubit.state,
        graphCubit: graphCubit,
        contextCubit: contextCubit,
      );
      await tester.tap(
        find.byKey(TestIds.key(TestIds.graphPersonContextTrust)),
      );
      await tester.pumpAndSettle();
      expect(contextCubit.trustCalls, 1);

      await _pumpPanel(
        tester,
        profile: const Profile(id: 'U-peer', displayName: 'Peer', myVote: 1),
        graphState: graphCubit.state,
        graphCubit: graphCubit,
        contextCubit: contextCubit,
      );
      final l10n = lookupL10n(const Locale('en'));
      await tester.tap(
        find.byKey(TestIds.key(TestIds.graphPersonContextTrust)),
      );
      await tester.pumpAndSettle();
      expect(contextCubit.untrustCalls, 0);
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.removeFromMyField),
      );
      await tester.pumpAndSettle();
      expect(contextCubit.untrustCalls, 1);
    });

    testWidgets('mutual with outgoing trust: Send without secondary Trust', (
      tester,
    ) async {
      const profile = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        myVote: 1,
        score: 1,
        rScore: 1,
      );
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );

      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
      expect(find.byTooltip(l10n.trustThisUser), findsNothing);
    });

    testWidgets('Send emits forward navigation', (tester) async {
      const profile = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        score: 1,
        rScore: 1,
      );
      final effects = FakeUiEffectPort();
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
        effects: effects,
      );

      await tester.tap(
        find.byKey(TestIds.key(TestIds.graphPersonContextSendRequest)),
      );
      await tester.pump();
      expect(
        effects.emitted.whereType<NavigatePush>().map((e) => e.path).toList(),
        ['$kPathForwardPerson/U-peer'],
      );
    });

    testWidgets('Request options emit forward navigation', (tester) async {
      const profile = Profile(id: 'U-peer', displayName: 'Peer', rScore: 1);
      final effects = FakeUiEffectPort();
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
        effects: effects,
      );

      await tester.tap(
        find.byKey(TestIds.key(TestIds.graphPersonContextRequestOptions)),
      );
      await tester.pump();
      expect(
        effects.emitted.whereType<NavigatePush>().map((e) => e.path).toList(),
        ['$kPathForwardPerson/U-peer'],
      );
    });

    testWidgets('View profile emits profile navigation', (tester) async {
      const profile = Profile(id: 'U-peer', displayName: 'Peer');
      final effects = FakeUiEffectPort();
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
        effects: effects,
      );

      await tester.tap(
        find.byKey(TestIds.key(TestIds.graphPersonContextViewProfile)),
      );
      await tester.pump();
      expect(
        effects.emitted.whereType<NavigatePush>().map((e) => e.path).toList(),
        ['$kPathProfileView/U-peer'],
      );
    });

    testWidgets('Show more calls expandNode', (tester) async {
      const profile = Profile(id: 'U-peer', displayName: 'Peer');
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
          hiddenNeighborCounts: {'U-peer': 2},
        ),
        canPageMoreFor: {'U-peer': true},
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );

      expect(
        find.byKey(TestIds.key(TestIds.graphPersonContextShowMore)),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(TestIds.key(TestIds.graphPersonContextShowMore)),
      );
      await tester.pump();
      expect(graphCubit.expandCalls, 1);
    });

    testWidgets('Show more hidden when canPageMore is false', (tester) async {
      const profile = Profile(id: 'U-peer', displayName: 'Peer');
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
          hiddenNeighborCounts: {'U-peer': 2},
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );

      expect(
        find.byKey(TestIds.key(TestIds.graphPersonContextShowMore)),
        findsNothing,
      );
    });

    testWidgets('close calls dismiss on context cubit', (tester) async {
      const profile = Profile(id: 'U-peer', displayName: 'Peer');
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      final contextCubit = _StubContextCubit();
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
        contextCubit: contextCubit,
      );

      await tester.tap(
        find.byKey(TestIds.key(TestIds.graphPersonContextClose)),
      );
      await tester.pump();
      expect(contextCubit.dismissCalls, 1);
    });

    testWidgets(
      'tab order: primary, secondary trust, profile, show more, close',
      (
        tester,
      ) async {
        const profile = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          score: 1,
          rScore: 1,
        );
        final graphCubit = _StubGraphCubit(
          initial: const GraphState(
            me: Profile(id: 'U-me', displayName: 'Me'),
            focus: 'U-peer',
            hiddenNeighborCounts: {'U-peer': 3},
          ),
          canPageMoreFor: {'U-peer': true},
        );
        await _pumpPanel(
          tester,
          profile: profile,
          graphState: graphCubit.state,
          graphCubit: graphCubit,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextSendRequest),
          ),
          isTrue,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextTrust),
          ),
          isTrue,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextViewProfile),
          ),
          isTrue,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextShowMore),
          ),
          isTrue,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextClose),
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'tab order: trust primary then request options before profile',
      (
        tester,
      ) async {
        const profile = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          rScore: 1,
        );
        final graphCubit = _StubGraphCubit(
          initial: const GraphState(
            me: Profile(id: 'U-me', displayName: 'Me'),
            focus: 'U-peer',
          ),
        );
        await _pumpPanel(
          tester,
          profile: profile,
          graphState: graphCubit.state,
          graphCubit: graphCubit,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextTrust),
          ),
          isTrue,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextRequestOptions),
          ),
          isTrue,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextViewProfile),
          ),
          isTrue,
        );

        await _tabToNextFocus(tester);
        expect(
          _focusAncestorHasKey(
            tester,
            TestIds.key(TestIds.graphPersonContextClose),
          ),
          isTrue,
        );
      },
    );

    testWidgets('limited shows neutral status line and keeps Send primary', (
      tester,
    ) async {
      const profile = Profile(
        id: 'U-peer',
        displayName: 'Peer',
        score: 1,
        rScore: 1,
        availability: Availability(isLimited: true),
      );
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
        ),
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
      );

      final l10n = lookupL10n(const Locale('en'));
      final status = find.descendant(
        of: find.byType(OtherProfileAvailabilityLine),
        matching: find.byType(TenturaStatusText),
      );
      expect(
        find.descendant(
          of: status,
          matching: find.text(l10n.availabilityLimitedTitle),
        ),
        findsOneWidget,
      );
      expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
      expect(find.text(l10n.profileRequestOptions), findsNothing);
    });

    testWidgets(
      'paused mutual MR removes send doors but keeps secondary Trust',
      (tester) async {
        final todayUtc = availabilityTodayUtc();
        final profile = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          score: 1,
          rScore: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        final graphCubit = _StubGraphCubit(
          initial: const GraphState(
            me: Profile(id: 'U-me', displayName: 'Me'),
            focus: 'U-peer',
          ),
        );
        await _pumpPanel(
          tester,
          profile: profile,
          graphState: graphCubit.state,
          graphCubit: graphCubit,
        );

        final l10n = lookupL10n(const Locale('en'));
        expect(
          find.textContaining('Not taking new requests until'),
          findsOneWidget,
        );
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileRequestUnavailable), findsNothing);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.byType(FilledButton), findsNothing);
      },
    );

    testWidgets(
      'paused viewer-only removes unavailable copy and request options',
      (tester) async {
        final todayUtc = availabilityTodayUtc();
        final profile = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          myVote: 1,
          score: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        final graphCubit = _StubGraphCubit(
          initial: const GraphState(
            me: Profile(id: 'U-me', displayName: 'Me'),
            focus: 'U-peer',
          ),
        );
        await _pumpPanel(
          tester,
          profile: profile,
          graphState: graphCubit.state,
          graphCubit: graphCubit,
        );

        final l10n = lookupL10n(const Locale('en'));
        expect(
          find.textContaining('Not taking new requests until'),
          findsOneWidget,
        );
        expect(find.text(l10n.profileRequestUnavailable), findsNothing);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
        expect(find.byTooltip(l10n.trustThisUser), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
      },
    );

    testWidgets(
      'paused subject-only keeps Trust primary without request options',
      (
        tester,
      ) async {
        final todayUtc = availabilityTodayUtc();
        final profile = Profile(
          id: 'U-peer',
          displayName: 'Peer',
          rScore: 1,
          availability: Availability(
            resumeOn: todayUtc.add(const Duration(days: 3)),
          ),
        );
        final graphCubit = _StubGraphCubit(
          initial: const GraphState(
            me: Profile(id: 'U-me', displayName: 'Me'),
            focus: 'U-peer',
          ),
        );
        await _pumpPanel(
          tester,
          profile: profile,
          graphState: graphCubit.state,
          graphCubit: graphCubit,
        );

        final l10n = lookupL10n(const Locale('en'));
        expect(find.byType(FilledButton), findsNothing);
        expect(find.byTooltip(l10n.trustThisUser), findsOneWidget);
        expect(find.text(l10n.profileRequestOptions), findsNothing);
        expect(find.text(l10n.profileSendRequestTo), findsNothing);
      },
    );

    testWidgets(
      '375×667 RU: a short person peek keeps both actions reachable',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        const profile = Profile(id: 'U-peer', displayName: 'Анна');
        final graphCubit = _StubGraphCubit(
          initial: const GraphState(
            me: Profile(id: 'U-me'),
            focus: 'U-peer',
          ),
        );
        final l10n = await L10n.delegate.load(const Locale('ru'));
        final labels = [
          l10n.constellationUnpinTarget,
          l10n.constellationHideFromField,
        ];
        await _pumpPanel(
          tester,
          profile: profile,
          graphState: graphCubit.state,
          graphCubit: graphCubit,
          size: kPhoneSurface,
          locale: const Locale('ru'),
          inCompactOverlay: true,
          // The pane can be shorter than the window (e.g. behind app chrome).
          mapStackHeight: 392,
          footer: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final label in labels)
                OutlinedButton(onPressed: () {}, child: Text(label)),
            ],
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Анна').hitTestable(), findsOneWidget);
        for (final label in labels) {
          final button = find.widgetWithText(OutlinedButton, label);
          await tester.ensureVisible(button);
          await tester.pump();
          expect(button.hitTestable(), findsOneWidget);
        }
      },
    );

    // #615: on an iPhone SE the bottom sheet cut "Show 1 more connections"
    // off at its edge. Every action must be reachable inside the sheet.
    testWidgets('compact sheet on 375x667: every action can be reached', (
      tester,
    ) async {
      const profile = Profile(
        id: 'U-peer',
        displayName: 'Peer With A Rather Long Display Name',
        myVote: 1,
        subjectExplicitlyTrustsViewer: true,
        isMutualFriend: true,
      );
      final graphCubit = _StubGraphCubit(
        initial: const GraphState(
          me: Profile(id: 'U-me', displayName: 'Me'),
          focus: 'U-peer',
          hiddenNeighborCounts: {'U-peer': 1},
        ),
        canPageMoreFor: {'U-peer': true},
      );
      await _pumpPanel(
        tester,
        profile: profile,
        graphState: graphCubit.state,
        graphCubit: graphCubit,
        size: const Size(375, 667),
        inCompactOverlay: true,
      );

      final panel = find.byKey(TestIds.key(TestIds.graphPersonContextPanel));
      expect(tester.getSize(panel).height, lessThanOrEqualTo(667 * 0.42));
      final showMore = find.byKey(
        TestIds.key(TestIds.graphPersonContextShowMore),
      );
      for (final action in [
        find.byKey(TestIds.key(TestIds.graphPersonContextViewProfile)),
        showMore,
      ]) {
        expect(action, findsOneWidget);
        await tester.ensureVisible(action);
        await tester.pump();
        expect(action.hitTestable(), findsOneWidget);
        final rect = tester.getRect(action);
        final sheet = tester.getRect(panel);
        expect(rect.top, greaterThanOrEqualTo(sheet.top));
        expect(rect.bottom, lessThanOrEqualTo(sheet.bottom));
      }
      await tester.tap(showMore);
      await tester.pump();
      expect(graphCubit.expandCalls, 1);
      expect(tester.takeException(), isNull);
    });
  });
}
