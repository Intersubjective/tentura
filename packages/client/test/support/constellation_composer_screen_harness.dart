import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_composer_sheet.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../features/constellation/fixtures/constellation_field_test_harness.dart';
import '../ui/effect/fake_ui_effect_port.dart';
import 'beacon_create_case_factory.dart';
import 'constellation_store_fixture.dart';
import 'fake_clock_port.dart';
import 'fake_wake_up_port.dart';
import 'test_forward_case.dart';
import 'test_realtime_sync.dart';
import 'people_tags_widget_harness.dart';

/// Viewer of the composer screen harness.
const composerHarnessEgo = Profile(id: 'ego', displayName: 'Ego');

/// A field whose people are [peers], each trusted by the viewer; every call
/// builds a fresh object, so a store reads it as a changed field.
ConstellationField composerHarnessField({
  List<String> peers = const ['a'],
}) => ConstellationField(
  loadedAt: DateTime.utc(2026, 10, 9),
  context: '',
  peers: [for (final id in peers) ConstellationPerson(id: id)],
  edges: [
    for (final id in peers)
      ConstellationTrustEdgeEntity(src: 'ego', dst: id, tier: 1),
  ],
  requests: const [
    ConstellationRequest(
      id: 'req-a',
      authorId: 'a',
      title: 'Need tools',
      status: 0,
      needs: ['tools'],
    ),
  ],
);

/// Serves [fieldBuilder] on every read and counts the reads.
final class ComposerHarnessRepository implements ConstellationRepositoryPort {
  ComposerHarnessRepository([ConstellationField Function()? fieldBuilder])
    : fieldBuilder = fieldBuilder ?? composerHarnessField;

  ConstellationField Function() fieldBuilder;

  int fetches = 0;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async {
    fetches++;
    return fieldBuilder();
  }
}

/// Forward candidates the composer may address; counts how often they are read.
final class ComposerHarnessForwardRepository implements ForwardRepository {
  ComposerHarnessForwardRepository({
    this.candidateIds = const ['a'],
    this.load,
  });

  final Future<Iterable<Profile>> Function()? load;

  final List<String> candidateIds;

  int candidateReads = 0;

  @override
  Future<Iterable<Profile>> fetchForwardCandidates({
    String context = '',
  }) async {
    candidateReads++;
    if (load case final fetch?) return fetch();
    return [for (final id in candidateIds) Profile(id: id)];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ComposerHarnessContextCubit extends Cubit<GraphPersonContextState>
    implements GraphPersonContextCubit {
  @override
  Stream<LazyWriteNotice> get lazyWriteNotices => const Stream.empty();

  @override
  Future<void> retryTrust([GraphTrustRevert? revert]) async {}

  ComposerHarnessContextCubit() : super(const GraphPersonContextState());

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

/// Loads the field once and returns the cubit; closes it when the test ends.
Future<ConstellationCubit> loadComposerHarnessCubit(
  ConstellationRepositoryPort repository, {
  ForwardRepository? forward,
  ConstellationStoreFixture? fixture,
}) async {
  final cubit = ConstellationCubit(
    case_:
        (fixture ??
                ConstellationStoreFixture(
                  repository,
                  accountId: composerHarnessEgo.id,
                ))
            .store,
    viewer: composerHarnessEgo,
    forwardCase: buildTestForwardCase(
      forward ?? ComposerHarnessForwardRepository(),
    ),
  );
  addTearDown(cubit.close);
  await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
  return cubit;
}

/// A store whose clock, wake-ups and field hints the test drives by hand.
({
  ConstellationStoreFixture fixture,
  FakeClockPort clock,
  FakeWakeUpPort wakeUp,
  TestRealtimeSyncPort realtime,
})
composerHarnessControlledStore(ConstellationRepositoryPort repository) {
  final clock = FakeClockPort(DateTime.utc(2026, 10, 9));
  final wakeUp = FakeWakeUpPort();
  final realtime = buildTestRealtimeSync();
  addTearDown(realtime.port.dispose);
  return (
    fixture: ConstellationStoreFixture(
      repository,
      accountId: composerHarnessEgo.id,
      clock: clock,
      wakeUp: wakeUp,
      realtime: realtime.case_,
    ),
    clock: clock,
    wakeUp: wakeUp,
    realtime: realtime.port,
  );
}

/// The composer as the screen builds it. A [peopleSnapshot] replaces the
/// fixed `a` addressee; closes the composer when the test ends.
ConstellationComposerCubit buildComposerHarnessComposer({
  Future<({Map<String, Offset> positions, Set<String> eligible})> Function()?
  peopleSnapshot,
  Set<String> eligible = const {'a'},
  bool skipForwardLoad = false,
  String Function(String)? personName,
}) {
  final composer = ConstellationComposerCubit(
    positions: const {},
    eligible: eligible,
    peopleSnapshot: peopleSnapshot,
    createCubitFactory: (kind) => BeaconCreateCubit(
      kind: kind,
      beaconCreateCase: buildBeaconCreateCase(),
      effects: FakeUiEffectPort(),
    ),
    forwardCubitFactory: (id) => ForwardCubit(
      beaconId: id,
      effects: FakeUiEffectPort(),
      embedded: skipForwardLoad,
      debugSkipInitialLoad: skipForwardLoad,
    ),
    personName: personName ?? (_) => 'Ann',
  );
  addTearDown(composer.close);
  return composer;
}

/// The screen's real candidate loader and name lookup, before the composing
/// scene has placed anyone. The normal Field remains independent of the feed.
Future<({ConstellationCubit field, ConstellationComposerCubit composer})>
loadCandidateComposer(
  ForwardRepository forward, {
  List<ConstellationPerson> peers = const [ConstellationPerson(id: 'map-only')],
  bool trusted = false,
  bool skipForwardLoad = false,
}) async {
  final field = await loadComposerHarnessCubit(
    ComposerHarnessRepository(
      () => ConstellationField(
        loadedAt: DateTime.utc(2026, 10, 9),
        context: '',
        peers: peers,
        edges: [
          if (trusted)
            for (final peer in peers)
              ConstellationTrustEdgeEntity(
                src: composerHarnessEgo.id,
                dst: peer.id,
                tier: 1,
              ),
        ],
      ),
    ),
    forward: forward,
  );
  final composer = buildComposerHarnessComposer(
    eligible: const {},
    skipForwardLoad: skipForwardLoad,
    peopleSnapshot: field.composerPeople,
    personName: field.composerPersonName,
  );
  return (field: field, composer: composer);
}

/// The composer's candidate read as the shared typed load state
/// (`ForwardCandidatesLoad`: loading, ready, empty or error), read the way the
/// sheet reads it. Null while the composer exposes no such state, so the
/// expectation names the missing state instead of a NoSuchMethodError.
ForwardCandidatesLoad? composerCandidatesLoad(
  ConstellationComposerCubit composer,
) {
  try {
    final Object? load = (composer as dynamic).candidatesLoad;
    return load is ForwardCandidatesLoad ? load : null;
    // Absent getter: report "no typed state" through the expectation.
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    return null;
  }
}

/// The failed read is published as [ForwardCandidatesError] carrying the
/// cause, not thrown and not replaced by a Field-peer fallback.
void expectTypedCandidateFailure(ConstellationComposerCubit composer) {
  final load = composerCandidatesLoad(composer);
  expect(
    load,
    isA<ForwardCandidatesError>().having(
      (e) => e.error,
      'error',
      isNotNull,
    ),
    reason: 'composer.candidatesLoad must be a typed ForwardCandidatesError',
  );
  expect(load!.isLoaded, isFalse);
}

/// Create, the composer's confirmation action.
TextButton composerCreateButton(WidgetTester tester) =>
    tester.widget<TextButton>(
      find.byKey(const Key('constellation.composer.create_button')),
    );

/// The candidate read failed as typed state the user can act on: nothing was
/// thrown past the composer, the shared load-error panel offers retry in
/// [locale], and Create stays disabled.
void expectCandidateLoadFailure(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) {
  expect(tester.takeException(), isNull, reason: 'no raw exception escapes');
  final panel = find.byType(ScreenLoadErrorPanel);
  expect(panel, findsOneWidget, reason: 'typed failure, shared error panel');
  expect(
    find.descendant(
      of: panel,
      matching: find.text(lookupL10n(locale).myWorkRetry),
    ),
    findsOneWidget,
  );
  expect(composerCreateButton(tester).onPressed, isNull);
}

/// No candidate failure is shown: the read is pending or succeeded.
void expectNoCandidateLoadFailure(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  expect(find.byType(ScreenLoadErrorPanel), findsNothing);
}

/// Mount only the sheet so an unplaced candidate stays unplaced. Do not
/// pumpAndSettle: a candidate request may deliberately still be pending.
Future<void> pumpCandidateSheet(
  WidgetTester tester,
  ConstellationComposerCubit composer, {
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: ConstellationComposerSheet(
            composer: composer,
            onOpenFullForm: (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> pumpComposerHarnessScreen(
  WidgetTester tester, {
  required ConstellationCubit cubit,
  required ConstellationComposerCubit composer,
  Size size = const Size(1280, 800),
  Locale locale = const Locale('en'),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ConstellationCubit>.value(value: cubit),
              BlocProvider(
                create: (_) => constellationSelectionForFieldBodyTests(),
              ),
              BlocProvider<ConstellationComposerCubit>.value(value: composer),
              BlocProvider(create: (_) => HomeTabReselectCubit()),
              BlocProvider<GraphPersonContextCubit>(
                create: (_) => ComposerHarnessContextCubit(),
              ),
              BlocProvider<ScreenCubit>(
                create: (_) => ScreenCubit(FakeUiEffectPort()),
              ),
            ],
            child: const ConstellationScreen(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}
