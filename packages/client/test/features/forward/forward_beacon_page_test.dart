import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/screen/forward_beacon_screen.dart';
import 'package:tentura/features/forward/ui/widget/compact_beacon_context_strip.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker_entry.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart' as dates;
import 'package:tentura/ui/test_ids.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'support/forward_preapproval_test_support.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _FakeInvitationRepository extends Fake implements InvitationRepository {
  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<InvitationsFetchResult> fetchMine({
    int pendingOffset = 0,
    int pendingLimit = 0,
    int acceptedOffset = 0,
    int acceptedLimit = 0,
  }) async => (
    pending: <InvitationEntity>[],
    accepted: <InvitationEntity>[],
    pendingCount: 0,
  );

  @override
  Future<InvitationFetchByIdResult?> fetchById(String id) async => null;

  @override
  Future<InvitationEntity> create({
    required String addresseeName,
    String? beaconId,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteById(String id) async {}

  @override
  Future<void> dispose() async {}
}

void _registerInvitationRepository() {
  final getIt = GetIt.I;
  unawaited(
    (() async {
      if (getIt.isRegistered<InvitationRepository>()) {
        await getIt.unregister<InvitationRepository>();
      }
    })(),
  );

  getIt.registerSingleton<InvitationRepository>(_FakeInvitationRepository());

  addTearDown(() {
    unawaited(
      (() async {
        if (getIt.isRegistered<InvitationRepository>()) {
          await getIt.unregister<InvitationRepository>();
        }
      })(),
    );
  });
}

void _registerUiEffectPort() {
  final getIt = GetIt.I;
  if (!getIt.isRegistered<UiEffectPort>()) {
    getIt.registerSingleton<UiEffectPort>(FakeUiEffectPort());
    addTearDown(() {
      unawaited(
        (() async {
          if (getIt.isRegistered<UiEffectPort>()) {
            await getIt.unregister<UiEffectPort>();
          }
        })(),
      );
    });
  }
}

Future<void> _pumpForwardPage(
  WidgetTester tester, {
  required ForwardCubit cubit,
  Size size = const Size(360, 780),
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ForwardCubit>.value(value: cubit),
            BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
          ],
          child: const ForwardBeaconPage(beaconId: 'b1'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

ForwardCubit _forwardCubitWithBeacon({
  Set<String> selectedIds = const {},
  Set<String> needs = const {},
}) {
  final cubit = ForwardCubit(
    beaconId: 'b1',
    debugSkipInitialLoad: true,
    effects: FakeUiEffectPort(),
  );

  final beacon = Beacon.empty.copyWith(
    id: 'aaaaaaaa-bbbb-cccc-dddd-1234567890ab',
    title: 'Test beacon',
    context: 'General',
    viewerCanForward: true,
    needs: needs,
    startAt: DateTime.utc(2025, 5, 12),
    endAt: DateTime.utc(2025, 5, 19),
  );

  cubit.emit(
    ForwardState(
      beaconId: 'b1',
      beacon: beacon,
      candidates: const [
        ForwardCandidate(
          profile: Profile(
            id: 'u1',
            displayName: 'Clara',
            rScore: 1,
            score: 70,
          ),
        ),
      ],
      selectedIds: selectedIds,
      candidatesLoad: const ForwardCandidatesReady(),
    ),
  );

  return cubit;
}

void main() {
  group('Request share pre-approval', () {
    testWidgets('only the author sees the option in English', (tester) async {
      final label = find.text(preapprovalLabelEn);
      await pumpPreapprovalForwardScreen(tester, viewer: preapprovalViewer);
      expect(find.byType(ForwardBeaconScreen), findsOneWidget);
      expect(find.text('Ира'), findsOneWidget);
      expect(label, findsNothing);
      // Recipient selectors are still available but are not the batch option.
      final recipientSelectors = preapprovalRecipients
          .map(TestIds.forwardRecipientCheckbox)
          .toSet();
      final batchCheckbox = find.descendant(
        of: find.byType(ForwardBeaconScreen),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Checkbox ||
              widget is CheckboxListTile ||
              (widget is Semantics &&
                  widget.properties.checked != null &&
                  !recipientSelectors.contains(widget.properties.identifier)),
        ),
      );
      expect(batchCheckbox, findsNothing);

      await pumpPreapprovalForwardScreen(tester);
      expect(label, findsOneWidget);
      expect(batchCheckbox, findsWidgets);
    });

    testWidgets('the author sees the formal Russian label', (tester) async {
      await pumpPreapprovalForwardScreen(tester, locale: const Locale('ru'));
      expect(find.text(preapprovalLabelRu), findsOneWidget);
    });

    for (final checked in [true, false]) {
      testWidgets(
        checked
            ? 'checking the option pre-approves the whole share batch'
            : 'the option starts unchecked and an ordinary batch does not pre-approve anyone',
        (tester) async {
          final sent = <WireSent>[];
          await withRemoteWire(preapprovalShareResponses, sent, (remote) async {
            final realtime = buildTestRealtimeSync();
            addTearDown(realtime.port.dispose);
            final repo = ForwardRepository(
              remote,
              UnusedBeaconRepository(),
              realtime.port,
            );
            addTearDown(repo.dispose);
            await pumpPreapprovalForwardScreen(
              tester,
              forwardCase: buildTestForwardCase(
                repo,
                accountId: preapprovalAuthor.id,
              ),
            );
            final label = find.text(preapprovalLabelEn);
            final initial = preapprovalCheckboxValue(tester, label);
            if (checked) {
              await checkPreapprovalOption(tester, label);
            }
            await sendPreapprovalBatch(tester);
            final shares = sent.where(
              (r) => r.operationName == 'ForwardBeacon',
            );
            expect(shares, hasLength(1));
            final variables = shares.single.variables;
            expect(
              variables['recipientIds'],
              unorderedEquals(preapprovalRecipients),
            );
            expect(
              variables['preapprove'],
              checked ? isTrue : isIn([false, null]),
            );
            expect(
              initial,
              isFalse,
              reason: 'The checkbox defaults to unchecked',
            );
          });
        },
      );
    }
  });

  for (final language in ['en', 'ru']) {
    testWidgets(
      'forward context date copy shows both endpoints without a year ($language)',
      (tester) async {
        _registerInvitationRepository();
        _registerUiEffectPort();
        final cubit = _forwardCubitWithBeacon();
        addTearDown(cubit.close);
        final start = DateTime(2025, 12, 31, 23, 59);
        final end = DateTime(2026);
        cubit.emit(
          cubit.state.copyWith(
            beacon: cubit.state.beacon!.copyWith(
              startAt: start.toUtc(),
              endAt: end.toUtc(),
            ),
          ),
        );
        await _pumpForwardPage(tester, cubit: cubit, locale: Locale(language));
        final firstDay = dates.formatShortDate(start.toUtc(), locale: language);
        final lastDay = dates.formatShortDate(end.toUtc(), locale: language);
        expect(
          find.descendant(
            of: find.byType(CompactBeaconContextStrip),
            matching: find.textContaining(
              '$firstDay—$lastDay',
            ),
          ),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'shared recipient entries on the forward screen avoid per-row compositing',
    (tester) async {
      _registerInvitationRepository();
      _registerUiEffectPort();
      final cubit = _forwardCubitWithBeacon();
      addTearDown(cubit.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<ForwardCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
            ],
            child: const ForwardBeaconScreen(beaconId: 'b1'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final picker = find.descendant(
        of: find.byType(ForwardBeaconScreen),
        matching: find.byType(ForwardRecipientPicker),
      );
      expect(picker, findsOneWidget);
      expect(tester.widget<ForwardRecipientPicker>(picker).embedded, isFalse);
      final entries = find.descendant(
        of: picker,
        matching: find.byType(ForwardRecipientPickerEntry),
      );
      expect(entries, findsOneWidget);
      expect(
        find.descendant(of: entries, matching: find.text('Clara')),
        findsOneWidget,
      );
      final violations = <String>[];
      void recordCompositing(String state) {
        for (final type in [
          Opacity,
          ClipPath,
          ShaderMask,
          BackdropFilter,
          ColorFiltered,
        ]) {
          if (find
              .descendant(of: entries, matching: find.byType(type))
              .evaluate()
              .isNotEmpty) {
            violations.add('$state entry contains $type');
          }
        }
      }

      recordCompositing('unselected');
      expect(cubit.state.selectedIds, isEmpty);
      await tester.tap(
        find.byKey(TestIds.key(TestIds.forwardRecipientCheckbox('u1'))),
      );
      await tester.pumpAndSettle();
      expect(cubit.state.selectedIds, contains('u1'));
      recordCompositing('selected');
      await tester.tap(
        find.descendant(
          of: entries,
          matching: find.byIcon(Icons.add_comment_outlined),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: entries, matching: find.byType(TextField)),
        findsOneWidget,
      );
      recordCompositing('note open');
      expect(tester.takeException(), isNull);
      expect(violations, isEmpty);
    },
  );
  testWidgets('compact forward page has no chip filters; shows scope row', (
    tester,
  ) async {
    _registerInvitationRepository();
    _registerUiEffectPort();

    final cubit = ForwardCubit(
      beaconId: 'b1',
      debugSkipInitialLoad: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);

    final beacon = Beacon.empty.copyWith(
      id: 'aaaaaaaa-bbbb-cccc-dddd-1234567890ab',
      title: 'Test beacon',
      context: 'General',
      startAt: DateTime.utc(2025, 5, 12),
      endAt: DateTime.utc(2025, 5, 19),
    );

    final candidates = [
      const ForwardCandidate(
        profile: Profile(
          id: 'u1',
          displayName: 'Clara',
          rScore: 1,
          score: 70,
        ),
      ),
      const ForwardCandidate(
        profile: Profile(
          id: 'u2',
          displayName: 'Zed',
          rScore: 1,
          score: 20,
        ),
      ),
    ];

    cubit.emit(
      ForwardState(
        beaconId: 'b1',
        beacon: beacon,
        candidates: candidates,
        candidatesLoad: const ForwardCandidatesReady(),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 780)),
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ForwardCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
            ],
            child: const ForwardBeaconPage(beaconId: 'b1'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FilterChip), findsNothing);
    expect(find.text('BEST NEXT'), findsNothing);
    expect(find.textContaining('Not yet seen'), findsOneWidget);
    expect(find.textContaining('Already involved'), findsOneWidget);
    expect(find.byType(CompactBeaconContextStrip), findsOneWidget);
  });

  testWidgets('search icon turns the header into an in-place search field', (
    tester,
  ) async {
    _registerInvitationRepository();
    _registerUiEffectPort();

    final cubit = ForwardCubit(
      beaconId: 'b1',
      debugSkipInitialLoad: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);

    final beacon = Beacon.empty.copyWith(
      id: 'id',
      title: 'T',
    );

    cubit.emit(
      ForwardState(
        beaconId: 'b1',
        beacon: beacon,
        candidatesLoad: const ForwardCandidatesEmpty(),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ForwardCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
            ],
            child: const ForwardBeaconPage(beaconId: 'b1'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CompactBeaconContextStrip), findsOneWidget);

    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();

    expect(find.text('search recipients'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('reason chip selection persists after list scroll', (
    tester,
  ) async {
    _registerInvitationRepository();
    _registerUiEffectPort();

    final cubit = ForwardCubit(
      beaconId: 'b1',
      debugSkipInitialLoad: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);

    final beacon = Beacon.empty.copyWith(id: 'b1', title: 'Test');

    final candidates = List.generate(
      8,
      (i) => ForwardCandidate(
        profile: Profile(
          id: 'u$i',
          displayName: 'User $i',
          rScore: 1,
          score: 50,
        ),
      ),
    );

    cubit.emit(
      ForwardState(
        beaconId: 'b1',
        beacon: beacon,
        candidates: candidates,
        selectedIds: {'u0'},
        recipientReasons: {
          'u0': ['transport'],
        },
        candidatesLoad: const ForwardCandidatesReady(),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 600)),
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ForwardCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
            ],
            child: const ForwardBeaconPage(beaconId: 'b1'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Label icon for u0 is visible and reasons are set (u0 is selected + has reasons).
    expect(find.byIcon(Icons.label_outline), findsOneWidget);

    // Scroll down past u0.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();

    // Scroll back up.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
    await tester.pumpAndSettle();

    // u0's label icon still present — cubit state preserved the reasons.
    expect(find.byIcon(Icons.label_outline), findsOneWidget);
    expect(cubit.state.recipientReasons['u0'], equals(['transport']));
  });

  testWidgets('collapsed composer has no proactive add-shared-note button', (
    tester,
  ) async {
    _registerInvitationRepository();
    _registerUiEffectPort();

    final cubit = ForwardCubit(
      beaconId: 'b1',
      debugSkipInitialLoad: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);

    cubit.emit(
      const ForwardState(candidatesLoad: ForwardCandidatesEmpty()),
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<ForwardCubit>.value(value: cubit),
            BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
          ],
          child: const ForwardBeaconPage(beaconId: 'b1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Removed: the reminder sheet shown on Forward-press already nudges
    // the user to add a shared note, so there's no proactive affordance.
    expect(find.text('Add shared note'), findsNothing);
  });

  testWidgets(
    'invite-new-person bar shows on both scope tabs, above the tab content',
    (tester) async {
      _registerInvitationRepository();
      _registerUiEffectPort();

      final cubit = _forwardCubitWithBeacon();
      addTearDown(cubit.close);

      await _pumpForwardPage(tester, cubit: cubit);

      expect(find.text('Invite new person'), findsOneWidget);

      await tester.tap(find.textContaining('Already involved'));
      await tester.pumpAndSettle();

      expect(find.text('Invite new person'), findsOneWidget);
    },
  );

  testWidgets(
    'invite bar stays pinned while the rest of the top sections scroll away; '
    'switching tabs resets the scroll back to the top',
    (tester) async {
      _registerInvitationRepository();
      _registerUiEffectPort();

      final candidates = List.generate(
        10,
        (i) => ForwardCandidate(
          profile: Profile(
            id: 'u$i',
            displayName: 'User $i',
            rScore: 1,
            score: 50,
          ),
        ),
      );

      final cubit = _forwardCubitWithBeacon();
      cubit.emit(cubit.state.copyWith(candidates: candidates));
      addTearDown(cubit.close);

      await _pumpForwardPage(
        tester,
        cubit: cubit,
        size: const Size(360, 600),
      );

      expect(find.text('Invite new person'), findsOneWidget);

      // A single drag on the outer scroll view carries recipient rows off
      // while the invite bar — pinned like the scope tab bar below it —
      // stays put, unlike the old fixed-header-plus-inner-list split.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();

      expect(find.text('Invite new person'), findsOneWidget);

      // Switching tabs resets the scroll position back to 0; the invite
      // bar is still reachable there too.
      await tester.tap(find.textContaining('Already involved'));
      await tester.pumpAndSettle();

      expect(find.text('Invite new person'), findsOneWidget);
    },
  );

  testWidgets('compact hints replace inline explainer paragraphs', (
    tester,
  ) async {
    _registerInvitationRepository();
    _registerUiEffectPort();

    const reachExplainer =
        'These are people you can reach. They get access only after they accept your forward.';
    const aheadHint =
        "After selecting someone, you can explain why you're forwarding and add a personal note.";

    final cubit = _forwardCubitWithBeacon();
    addTearDown(cubit.close);

    await _pumpForwardPage(tester, cubit: cubit);

    expect(find.text(reachExplainer), findsNothing);
    expect(find.text(aheadHint), findsNothing);
  });

  testWidgets(
    'invite bar keeps Invite new person and adds clear-selection once a recipient is picked',
    (
      tester,
    ) async {
      _registerInvitationRepository();
      _registerUiEffectPort();

      final cubit = _forwardCubitWithBeacon();
      addTearDown(cubit.close);

      await _pumpForwardPage(tester, cubit: cubit);
      expect(find.text('Invite new person'), findsOneWidget);
      expect(find.byTooltip('Clear selection'), findsNothing);

      cubit.toggleSelection('u1');
      await tester.pumpAndSettle();

      expect(find.text('Invite new person'), findsOneWidget);
      expect(find.byTooltip('Clear selection'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear selection'));
      await tester.pumpAndSettle();

      expect(find.text('Invite new person'), findsOneWidget);
      expect(find.byTooltip('Clear selection'), findsNothing);
      expect(cubit.state.selectedIds, isEmpty);
    },
  );

  testWidgets('forward page layout has no overflow at compact widths', (
    tester,
  ) async {
    _registerInvitationRepository();
    _registerUiEffectPort();

    final cubit = _forwardCubitWithBeacon(
      needs: {'transport', 'tools', 'housing'},
    );
    addTearDown(cubit.close);

    for (final size in [
      const Size(320, 640),
      const Size(360, 780),
      const Size(720, 900),
    ]) {
      await _pumpForwardPage(tester, cubit: cubit, size: size);
      expect(tester.takeException(), isNull);
    }
  });
}
