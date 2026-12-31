import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/features/forward/ui/widget/per_recipient_note_input.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import 'package:tentura/ui/test_ids.dart';

import '../../support/avatar_rating_paints.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'support/picker_add_person_driver.dart';
import 'support/forward_send_form_driver.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  _MockProfileCubit([this.state = const ProfileState()]);

  @override
  final ProfileState state;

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

final _en = lookupL10n(const Locale('en'));

Finder _inviteRow() => find.byKey(TestIds.key(TestIds.forwardInviteNewPerson));

/// «Whom to invite», the picker with notes on its rows, with Alex picked.
ForwardCubit _alexSelectedPickerCubit() {
  return ForwardCubit(
    beaconId: 'draft-1',
    debugSkipInitialLoad: true,
    embedded: true,
    effects: FakeUiEffectPort(),
  )..emit(
    ForwardState(
      beaconId: 'draft-1',
      targetProfile: ForwardTargetProfile.postBudInvite,
      beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
      candidates: const [
        ForwardCandidate(
          profile: Profile(
            id: 'u1',
            displayName: 'Alex',
            score: 10,
            rScore: 1,
          ),
        ),
      ],
      selectedIds: {'u1'},
      candidatesLoad: const ForwardCandidatesReady(),
    ),
  );
}

void _expectPersonalNoteEditorPrimaryFocus(WidgetTester tester) {
  final editor = tester.widget<EditableText>(
    find.descendant(
      of: find.byType(PerRecipientNoteInput),
      matching: find.byType(EditableText),
    ),
  );
  expect(FocusManager.instance.primaryFocus, same(editor.focusNode));
  expect(tester.testTextInput.hasAnyClients, isTrue);
}

/// Embedded pickers always show the pinned recipient search field (#894).
Finder _embeddedRecipientSearchField() => find.descendant(
  of: find.byType(ForwardRecipientPicker),
  matching: find.byType(TenturaSearchField),
);

void _expectOnlyEmbeddedSearchField(WidgetTester tester) {
  expect(_embeddedRecipientSearchField(), findsOneWidget);
}

void _expectEmbeddedSearchAndPersonalNoteFields(WidgetTester tester) {
  expect(_embeddedRecipientSearchField(), findsOneWidget);
  expect(find.byType(PerRecipientNoteInput), findsOneWidget);
}

Future<void> _pumpPickerSurface(
  WidgetTester tester, {
  required ForwardCubit cubit,
  required Locale locale,
  required Size surfaceSize,
  bool embedded = true,
  ProfileState profile = const ProfileState(),
}) async {
  await tester.binding.setSurfaceSize(surfaceSize);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    // Above the navigator, as in the app: the send form reads it too.
    BlocProvider<ProfileCubit>.value(
      value: _MockProfileCubit(profile),
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<ForwardCubit>.value(value: cubit),
          ],
          child: Scaffold(
            body: ForwardRecipientPicker(
              beaconId: 'draft-1',
              embedded: embedded,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapAddNoteAndPumpForFocus(
  WidgetTester tester,
  Finder addNote,
) async {
  await tester.tap(addNote);
  await tester.pump();
  await tester.pump();
}

void main() {
  setUp(() {
    if (!GetIt.I.isRegistered<UiEffectPort>()) {
      GetIt.I.registerSingleton<UiEffectPort>(FakeUiEffectPort());
    }
    if (!GetIt.I.isRegistered<InvitationRepository>()) {
      GetIt.I.registerSingleton<InvitationRepository>(
        _FakeInvitationRepository(),
      );
    }
  });

  tearDown(() async {
    if (GetIt.I.isRegistered<InvitationRepository>()) {
      await GetIt.I.unregister<InvitationRepository>();
    }
    if (GetIt.I.isRegistered<UiEffectPort>()) {
      await GetIt.I.unregister<UiEffectPort>();
    }
  });
  for (final language in ['en', 'ru']) {
    testWidgets(
      'stable recipient checkbox selects and enables send ($language)',
      (tester) async {
        final cubit = ForwardCubit(
          beaconId: 'draft-1',
          debugSkipInitialLoad: true,
          embedded: true,
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        cubit.emit(
          ForwardState(
            beaconId: 'draft-1',
            beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
            candidates: const [
              ForwardCandidate(
                profile: Profile(
                  id: 'u1',
                  displayName: 'Alex',
                  score: 10,
                  rScore: 1,
                ),
              ),
            ],
            candidatesLoad: const ForwardCandidatesReady(),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            theme: TenturaTheme.light(),
            home: MultiBlocProvider(
              providers: [
                BlocProvider<ForwardCubit>.value(value: cubit),
                BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
              ],
              child: Scaffold(
                body: BlocBuilder<ForwardCubit, ForwardState>(
                  builder: (context, state) => ForwardRecipientPicker(
                    beaconId: 'draft-1',
                    embedded: true,
                    onSendPressed: () {},
                    sendEnabled: state.selectedIds.isNotEmpty,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final submit = find.byKey(TestIds.key(TestIds.forwardSubmit));
        expect(tester.widget<OutlinedButton>(submit).onPressed, isNull);
        await tester.tap(
          find.byKey(TestIds.key(TestIds.forwardRecipientCheckbox('u1'))),
        );
        await tester.pumpAndSettle();
        expect(cubit.state.selectedIds, {'u1'});
        expect(tester.widget<OutlinedButton>(submit).onPressed, isNotNull);
      },
    );
  }

  Future<void> pumpSingleCandidate(
    WidgetTester tester, {
    required String displayName,
  }) async {
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
        candidates: [
          ForwardCandidate(
            profile: Profile(
              id: 'u1',
              displayName: displayName,
              score: 10,
              rScore: 1,
            ),
          ),
        ],
        candidatesLoad: const ForwardCandidatesReady(),
      ),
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
          child: Scaffold(
            body: BlocBuilder<ForwardCubit, ForwardState>(
              builder: (context, state) => ForwardRecipientPicker(
                beaconId: 'draft-1',
                embedded: true,
                onSendPressed: () {},
                sendEnabled: state.selectedIds.isNotEmpty,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('recipient checkbox is named after the person (B071)', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpSingleCandidate(tester, displayName: 'Alex');

    final checkbox = find.byKey(
      TestIds.key(TestIds.forwardRecipientCheckbox('u1')),
    );
    expect(
      tester.getSemantics(checkbox),
      isSemantics(
        label: 'Alex',
        hasCheckedState: true,
        isChecked: false,
        hasTapAction: true,
        onTapHint: 'Select',
      ),
    );

    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(checkbox),
      isSemantics(label: 'Alex', isChecked: true, onTapHint: 'Remove'),
    );
    handle.dispose();
  });

  testWidgets('nameless recipient checkbox still has a label (B071)', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    // Fails on the base: the label was the empty name, so the box read as
    // a bare "checkbox, not checked".
    await pumpSingleCandidate(tester, displayName: '');

    expect(
      tester.getSemantics(
        find.byKey(TestIds.key(TestIds.forwardRecipientCheckbox('u1'))),
      ),
      isSemantics(label: 'Select', hasCheckedState: true, isChecked: false),
    );
    handle.dispose();
  });

  testWidgets(
    'the embedded Request offers separate Add person and publication invitation actions',
    (tester) async {
      final l10n = lookupL10n(const Locale('en'));
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        embedded: true,
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
        debugInitialState: ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(
            id: 'draft-1',
            title: 'Draft',
            viewerCanForward: true,
          ),
          candidates: const [
            ForwardCandidate(
              profile: Profile(id: 'u1', displayName: 'Alex'),
            ),
          ],
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );
      addTearDown(cubit.close);
      await _pumpPickerSurface(
        tester,
        cubit: cubit,
        locale: const Locale('en'),
        surfaceSize: const Size(800, 900),
        profile: const ProfileState(profile: Profile(id: 'Uviewer000001')),
      );
      expect(pickerPublicationInvite(l10n).hitTestable(), findsWidgets);
      expect(pickerAddPerson(l10n).hitTestable(), findsOneWidget);
    },
  );

  testWidgets('embedded ForwardRecipientPicker hides standalone send CTA', (
    tester,
  ) async {
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
        candidates: const [
          ForwardCandidate(
            profile: Profile(
              id: 'u1',
              displayName: 'Alex',
              score: 10,
              rScore: 1,
            ),
          ),
        ],
        selectedIds: {'u1'},
        candidatesLoad: const ForwardCandidatesReady(),
      ),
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
          child: const Scaffold(
            body: ForwardRecipientPicker(
              beaconId: 'draft-1',
              embedded: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(forwardFooterButton, findsNothing);
    expect(find.byTooltip('Close'), findsNothing);
  });

  testWidgets(
    'recipient picker shows rated mutual contacts without avatar rating marks',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
          candidates: const [
            ForwardCandidate(profile: mutuallyTrustedRatedProfile),
          ],
          selectedIds: {mutuallyTrustedRatedProfile.id},
          candidatesLoad: const ForwardCandidatesReady(),
        ),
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
            child: const Scaffold(
              body: ForwardRecipientPicker(
                beaconId: 'draft-1',
                embedded: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(mutuallyTrustedRatedProfile.displayName),
        findsOneWidget,
      );
      final avatar = avatarFor(mutuallyTrustedRatedProfile.id);
      expect(avatar, findsOneWidget);
      expect(avatarRatingPaints(tester, avatar), isEmpty);
    },
  );

  testWidgets(
    'embedded ForwardRecipientPicker hands the send of its form to the host',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
          candidates: const [
            ForwardCandidate(
              profile: Profile(id: 'u1', displayName: 'Alex'),
            ),
          ],
          selectedIds: {'u1'},
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );
      var sendPressed = false;

      await tester.pumpWidget(
        // Above the navigator, as in the app: the send form reads it too.
        BlocProvider<ProfileCubit>.value(
          value: _MockProfileCubit(),
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            theme: TenturaTheme.light(),
            home: MultiBlocProvider(
              providers: [
                BlocProvider<ForwardCubit>.value(value: cubit),
              ],
              child: Scaffold(
                body: ForwardRecipientPicker(
                  beaconId: 'draft-1',
                  embedded: true,
                  onSendPressed: () => sendPressed = true,
                  sendEnabled: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(_en.forwardNextToCount(1)), findsOneWidget);
      await openForwardSendForm(tester);
      expect(sendPressed, isFalse, reason: 'the form is the last step');
      await sendFromForwardForm(tester);
      expect(sendPressed, isTrue);
    },
  );

  testWidgets(
    'embedded ForwardRecipientPicker keeps send disabled when sendEnabled is false',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
          candidates: const [
            ForwardCandidate(
              profile: Profile(id: 'u1', displayName: 'Alex'),
            ),
          ],
          selectedIds: {'u1'},
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );
      var sendPressed = false;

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
            child: Scaffold(
              body: ForwardRecipientPicker(
                beaconId: 'draft-1',
                embedded: true,
                onSendPressed: () => sendPressed = true,
                sendEnabled: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The button keeps its label while disabled (#720).
      expect(find.text(_en.forwardNextToCount(1)), findsOneWidget);
      await tester.tap(find.text(_en.forwardNextToCount(1)));
      await tester.pumpAndSettle();
      expect(find.byType(ForwardSendForm), findsNothing);
      expect(sendPressed, isFalse);
    },
  );

  testWidgets(
    'ForwardRecipientPicker shows a spinner while candidatesLoad is loading',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        const ForwardState(
          beaconId: 'draft-1',
          candidatesLoad: ForwardCandidatesLoading(),
        ),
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
            child: const Scaffold(
              body: ForwardRecipientPicker(
                beaconId: 'draft-1',
                embedded: true,
              ),
            ),
          ),
        ),
      );
      // Deliberately bounded pumps, not pumpAndSettle: the adaptive spinner
      // animates indefinitely and would never let pumpAndSettle return.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text(_en.forwardEmptyNoContactsTitle), findsNothing);
    },
  );

  testWidgets(
    'ForwardRecipientPicker shows an error panel with retry on candidatesLoad error',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          candidatesLoad: ForwardCandidatesError(Exception('network down')),
        ),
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
            child: const Scaffold(
              body: ForwardRecipientPicker(
                beaconId: 'draft-1',
                embedded: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text("Couldn't load"), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text(_en.forwardEmptyNoContactsTitle), findsNothing);

      // Tapping retry must not throw even though this harness has no
      // backing ForwardCase to actually reload from.
      await tester.tap(find.text('Try again'));
      await tester.pump();
    },
  );

  for (final load in [
    const ForwardCandidatesLoading(),
    ForwardCandidatesError(Exception('network down')),
  ]) {
    testWidgets('the route keeps Close while it shows ${load.runtimeType}', (
      tester,
    ) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(ForwardState(beaconId: 'draft-1', candidatesLoad: load));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: BlocProvider<ForwardCubit>.value(
            value: cubit,
            child: const Scaffold(
              body: ForwardRecipientPicker(beaconId: 'draft-1'),
            ),
          ),
        ),
      );
      // The spinner never settles.
      await tester.pump();

      expect(find.byType(TenturaTopBar), findsOneWidget);
      expect(find.byIcon(Icons.close).hitTestable(), findsOneWidget);
      expect(find.text(_en.forwardBeaconTitle), findsOneWidget);
    });
  }

  testWidgets(
    'ForwardRecipientPicker shows the empty-contacts message only once '
    'candidatesLoad is genuinely empty',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        const ForwardState(
          beaconId: 'draft-1',
          candidatesLoad: ForwardCandidatesEmpty(),
        ),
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
            child: const Scaffold(
              body: ForwardRecipientPicker(
                beaconId: 'draft-1',
                embedded: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // #252: what is missing and how to start.
      expect(find.text(_en.forwardEmptyNoContactsTitle), findsOneWidget);
      expect(find.text(_en.forwardEmptyNoContactsBody), findsOneWidget);
      // A create-flow draft that cannot mint an invite does not offer one:
      // leaving for People › Invitations would abandon the draft.
      expect(_inviteRow(), findsNothing);
      expect(find.byKey(TenturaEmptyState.actionKey), findsNothing);
      expect(find.text("Couldn't load"), findsNothing);
    },
  );

  testWidgets(
    'the genuinely empty picker offers an invite where it can mint one',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'b1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        ForwardState(
          beaconId: 'b1',
          beacon: Beacon.empty.copyWith(id: 'b1', viewerCanForward: true),
          candidatesLoad: const ForwardCandidatesEmpty(),
        ),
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
            child: const Scaffold(
              body: ForwardRecipientPicker(beaconId: 'b1', embedded: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(_en.forwardEmptyNoContactsTitle), findsOneWidget);
      expect(_inviteRow().hitTestable(), findsOneWidget);
      expect(find.byKey(TenturaEmptyState.actionKey), findsNothing);
    },
  );

  testWidgets(
    'the genuinely empty picker on a RU phone offers the invite row (#1050)',
    (tester) async {
      await usePhoneSurface(tester);
      final cubit = ForwardCubit(
        beaconId: 'b1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        ForwardState(
          beaconId: 'b1',
          beacon: Beacon.empty.copyWith(id: 'b1', viewerCanForward: true),
          candidatesLoad: const ForwardCandidatesEmpty(),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<ForwardCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
            ],
            child: const Scaffold(
              body: ForwardRecipientPicker(beaconId: 'b1', embedded: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final l10n = lookupL10n(const Locale('ru'));
      expect(_inviteRow().hitTestable(), findsOneWidget);
      expect(find.text(l10n.forwardInviteNewPerson), findsOneWidget);
      expect(
        find.text(l10n.forwardEmptyNoContactsTitle).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the genuinely empty picker on a RU phone invites someone you trust where '
    'no invite to this Request is possible (#1050)',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'draft-1', viewerCanForward: false),
          candidatesLoad: const ForwardCandidatesEmpty(),
        ),
      );
      await _pumpPickerSurface(
        tester,
        cubit: cubit,
        locale: const Locale('ru'),
        surfaceSize: kPhoneSurface,
        embedded: false,
      );

      expect(_inviteRow(), findsNothing);
      await tester.tap(
        find.text('Пригласить того, кому доверяете').hitTestable(),
      );
      await tester.pump();
      expect(navigator.intents, const [NavIntent('openInvitations')]);
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> pumpPicker(
    WidgetTester tester, {
    required ForwardCubit cubit,
    bool embedded = false,
    VoidCallback? onSendPressed,
    bool sendEnabled = false,
  }) async {
    await tester.pumpWidget(
      // Above the navigator, as in the app: the send form reads it too.
      BlocProvider<ProfileCubit>.value(
        value: _MockProfileCubit(),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: BlocProvider<ForwardCubit>.value(
            value: cubit,
            child: Scaffold(
              body: ForwardRecipientPicker(
                beaconId: 'draft-1',
                embedded: embedded,
                onSendPressed: onSendPressed,
                sendEnabled: sendEnabled,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('#893 + Note focuses the note field for typing', () {
    testWidgets('desktop EN: open, type, blur, reopen from preview', (
      tester,
    ) async {
      final cubit = _alexSelectedPickerCubit();
      addTearDown(cubit.close);
      await _pumpPickerSurface(
        tester,
        cubit: cubit,
        locale: const Locale('en'),
        surfaceSize: const Size(1280, 800),
      );

      _expectOnlyEmbeddedSearchField(tester);
      await _tapAddNoteAndPumpForFocus(
        tester,
        find.byTooltip('Add a note for Alex'),
      );
      _expectEmbeddedSearchAndPersonalNoteFields(tester);
      _expectPersonalNoteEditorPrimaryFocus(tester);

      const typed = 'hello without enterText';
      tester.testTextInput.enterText(typed);
      await tester.pump();
      expect(cubit.state.perRecipientNotes['u1'], typed);

      // A bare unfocus can be view/helper parking and keeps a non-empty note
      // open (#893 r4); an outside tap is the blur that collapses it.
      await tester.tapAt(const Offset(180, 12));
      await tester.pumpAndSettle();
      _expectOnlyEmbeddedSearchField(tester);
      expect(find.text(typed), findsOneWidget);

      await _tapAddNoteAndPumpForFocus(tester, find.text(typed));
      _expectPersonalNoteEditorPrimaryFocus(tester);
      tester.testTextInput.enterText('$typed more');
      await tester.pump();
      expect(cubit.state.perRecipientNotes['u1'], '$typed more');
    });

    testWidgets('phone RU: open, type, blur collapses field', (tester) async {
      final cubit = _alexSelectedPickerCubit();
      addTearDown(cubit.close);
      cubit.emit(
        cubit.state.copyWith(
          candidates: const [
            ForwardCandidate(
              profile: Profile(
                id: 'u1',
                displayName: 'Алекс',
                score: 10,
                rScore: 1,
              ),
            ),
          ],
        ),
      );
      await _pumpPickerSurface(
        tester,
        cubit: cubit,
        locale: const Locale('ru'),
        surfaceSize: kPhoneSurface,
      );

      await _tapAddNoteAndPumpForFocus(
        tester,
        find.byTooltip('Добавить заметку для Алекс'),
      );
      _expectPersonalNoteEditorPrimaryFocus(tester);
      tester.testTextInput.enterText('заметка');
      await tester.pump();
      expect(cubit.state.perRecipientNotes['u1'], 'заметка');

      // An outside tap, not a bare unfocus, collapses a non-empty note (#893 r4).
      await tester.tapAt(const Offset(180, 12));
      await tester.pumpAndSettle();
      _expectOnlyEmbeddedSearchField(tester);
      expect(find.text('заметка'), findsOneWidget);
    });

    testWidgets('keyboard Enter on + Note focuses the editor', (tester) async {
      final cubit = _alexSelectedPickerCubit();
      addTearDown(cubit.close);
      await _pumpPickerSurface(
        tester,
        cubit: cubit,
        locale: const Locale('en'),
        surfaceSize: const Size(1280, 800),
      );

      final noteControl = find.byTooltip('Add a note for Alex');
      Tristate focused() => tester
          .getSemantics(noteControl)
          .getSemanticsData()
          .flagsCollection
          .isFocused;

      for (var i = 0; i < 40 && focused() != Tristate.isTrue; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focused(), Tristate.isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      _expectPersonalNoteEditorPrimaryFocus(tester);
      tester.testTextInput.enterText('from keyboard');
      await tester.pump();
      expect(cubit.state.perRecipientNotes['u1'], 'from keyboard');
    });
  });

  testWidgets('personal note opens from + Note control, not on tick', (
    tester,
  ) async {
    final cubit = _alexSelectedPickerCubit();
    addTearDown(cubit.close);

    await pumpPicker(tester, cubit: cubit, embedded: true);

    _expectOnlyEmbeddedSearchField(tester);
    await tester.tap(find.byTooltip('Add a note for Alex'));
    await tester.pumpAndSettle();
    _expectEmbeddedSearchAndPersonalNoteFields(tester);
  });

  testWidgets('the form shows the note already written for one person', (
    tester,
  ) async {
    final cubit = ForwardCubit(
      beaconId: 'draft-1',
      debugSkipInitialLoad: true,
      embedded: true,
      effects: FakeUiEffectPort(),
    );
    cubit.emit(
      ForwardState(
        beaconId: 'draft-1',
        beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
        candidates: const [
          ForwardCandidate(
            profile: Profile(
              id: 'u1',
              displayName: 'Alex',
              score: 10,
              rScore: 1,
            ),
          ),
        ],
        selectedIds: {'u1'},
        perRecipientNotes: {'u1': 'leftover typed note'},
        candidatesLoad: const ForwardCandidatesReady(),
      ),
    );
    var sendPressed = false;

    await pumpPicker(
      tester,
      cubit: cubit,
      embedded: true,
      onSendPressed: () => sendPressed = true,
      sendEnabled: true,
    );

    await openForwardSendForm(tester);
    expect(find.text('leftover typed note'), findsOneWidget);
    expect(find.byKey(ForwardSendForm.sharedNoteKey), findsNothing);

    await sendFromForwardForm(tester);
    expect(sendPressed, isTrue);
    expect(cubit.state.perRecipientNotes, {'u1': 'leftover typed note'});
  });

  testWidgets(
    'a shared note already written stays visible for one person and is sent '
    'as it is',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
          candidates: const [
            ForwardCandidate(
              profile: Profile(
                id: 'u1',
                displayName: 'Alex',
                score: 10,
                rScore: 1,
              ),
            ),
          ],
          selectedIds: {'u1'},
          note: 'composer shared',
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );
      var sendPressed = false;

      await pumpPicker(
        tester,
        cubit: cubit,
        embedded: true,
        onSendPressed: () => sendPressed = true,
        sendEnabled: true,
      );
      await openForwardSendForm(tester);
      expect(
        find.descendant(
          of: find.byKey(ForwardSendForm.sharedNoteKey),
          matching: find.text('composer shared'),
        ),
        findsOneWidget,
      );
      await sendFromForwardForm(tester);

      expect(sendPressed, isTrue);
      expect(cubit.state.note, 'composer shared');
    },
  );

  testWidgets(
    'clearing the shared note in the form sends two people without one',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'b1', title: 'Open request'),
          candidates: const [
            ForwardCandidate(
              profile: Profile(
                id: 'u1',
                displayName: 'Alex',
                score: 10,
                rScore: 1,
              ),
            ),
            ForwardCandidate(
              profile: Profile(
                id: 'u2',
                displayName: 'Blake',
                score: 10,
                rScore: 1,
              ),
            ),
          ],
          selectedIds: {'u1', 'u2'},
          note: 'composer shared',
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );

      var sendPressed = false;

      await pumpPicker(
        tester,
        cubit: cubit,
        embedded: true,
        onSendPressed: () => sendPressed = true,
        sendEnabled: true,
      );
      await openForwardSendForm(tester);

      expect(find.text('composer shared'), findsOneWidget);
      await tester.enterText(find.byKey(ForwardSendForm.sharedNoteKey), '');
      await sendFromForwardForm(tester);

      expect(sendPressed, isTrue);
      expect(cubit.state.note, '');
    },
  );

  testWidgets(
    'closing the form does not reach the send of the host',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
          candidates: const [
            ForwardCandidate(
              profile: Profile(
                id: 'u1',
                displayName: 'Alex',
                score: 10,
                rScore: 1,
              ),
            ),
            ForwardCandidate(
              profile: Profile(
                id: 'u2',
                displayName: 'Blake',
                score: 10,
                rScore: 1,
              ),
            ),
          ],
          selectedIds: {'u1', 'u2'},
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );
      var sendPressed = false;

      await pumpPicker(
        tester,
        cubit: cubit,
        embedded: true,
        onSendPressed: () => sendPressed = true,
        sendEnabled: true,
      );
      await openForwardSendForm(tester);
      await tester.tap(find.byType(TenturaDismissButton));
      await tester.pumpAndSettle();

      expect(find.byType(ForwardSendForm), findsNothing);
      expect(sendPressed, isFalse);
      expect(cubit.state.selectedIds, {'u1', 'u2'});
    },
  );

  testWidgets(
    'recipient avatar on forward screen does not navigate on tap',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
          candidates: const [
            ForwardCandidate(
              profile: Profile(
                id: 'u1',
                displayName: 'Alex',
                score: 10,
                rScore: 1,
              ),
            ),
          ],
          selectedIds: const {},
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );

      await pumpPicker(tester, cubit: cubit, embedded: true);

      final avatarFinder = find.byType(SelfAwareAvatar);
      expect(avatarFinder, findsOneWidget);

      final avatar = tester.widget<SelfAwareAvatar>(avatarFinder);
      expect(avatar.onTap, isNull);
    },
  );

  testWidgets(
    'the chain shows the composer with enabled send for a selection',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'b1',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'b1',
          beacon: Beacon.empty.copyWith(id: 'b1', title: 'Open request'),
          showsChain: true,
          candidates: const [
            ForwardCandidate(
              profile: Profile(
                id: 'u1',
                displayName: 'Alex',
                score: 10,
                rScore: 1,
              ),
              involvement: CandidateInvolvement.watching,
            ),
          ],
          selectedIds: {'u1'},
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );

      await pumpPicker(tester, cubit: cubit);

      expect(find.byKey(TestIds.key(TestIds.forwardSubmit)), findsOneWidget);
      expect(find.text(_en.forwardNextToCount(1)), findsOneWidget);
      final button = tester.widget<OutlinedButton>(
        find.byKey(TestIds.key(TestIds.forwardSubmit)),
      );
      expect(button.onPressed, isNotNull);
    },
  );

  group('#440 recipient groups', () {
    ForwardCubit groupedCubit({
      bool showsChain = false,
      List<ForwardCandidate> candidates = const [
        ForwardCandidate(
          profile: Profile(
            id: 'stranger',
            displayName: 'Kesi',
            score: 50,
            rScore: 1,
          ),
          reach: ForwardReach(kind: ForwardReachKind.wider),
        ),
        ForwardCandidate(
          profile: Profile(
            id: 'friend',
            displayName: 'Vadim',
            score: 5,
            rScore: 1,
            myVote: 1,
          ),
          reach: ForwardReach(kind: ForwardReachKind.direct),
        ),
      ],
    }) {
      final cubit = ForwardCubit(
        beaconId: 'draft-1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      cubit.emit(
        ForwardState(
          beaconId: 'draft-1',
          beacon: Beacon.empty.copyWith(id: 'draft-1', title: 'Draft'),
          candidates: candidates,
          showsChain: showsChain,
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );
      return cubit;
    }

    testWidgets('direct contacts come first under their own header', (
      tester,
    ) async {
      final cubit = groupedCubit();
      addTearDown(cubit.close);
      await pumpPicker(tester, cubit: cubit, embedded: true);

      final direct = find.byKey(ForwardRecipientPicker.directSectionKey);
      expect(direct, findsOneWidget);
      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.forwardSectionDirectContacts), findsOneWidget);
      expect(find.text(l10n.forwardSectionWiderNetwork), findsNothing);
      expect(find.text(l10n.forwardSectionThroughConnections), findsNothing);
      expect(
        find.byKey(ForwardRecipientPicker.widerExpanderKey),
        findsOneWidget,
      );
      expect(find.text('Kesi'), findsNothing);
      expect(
        find.text('1 more person in your wider network'),
        findsOneWidget,
      );
      final directY = tester.getTopLeft(direct).dy;
      final vadimY = tester.getTopLeft(find.text('Vadim')).dy;
      final expanderY = tester
          .getTopLeft(find.byKey(ForwardRecipientPicker.widerExpanderKey))
          .dy;
      expect(directY, lessThan(vadimY));
      expect(vadimY, lessThan(expanderY));
    });

    testWidgets('no direct contacts: wider rows without header or expander', (
      tester,
    ) async {
      final cubit = groupedCubit(
        candidates: const [
          ForwardCandidate(
            profile: Profile(id: 'stranger', displayName: 'Kesi', score: 5),
            reach: ForwardReach(kind: ForwardReachKind.wider),
          ),
        ],
      );
      addTearDown(cubit.close);
      await pumpPicker(tester, cubit: cubit, embedded: true);

      expect(
        find.byKey(ForwardRecipientPicker.directSectionKey),
        findsNothing,
      );
      expect(
        find.byKey(ForwardRecipientPicker.widerSectionKey),
        findsNothing,
      );
      expect(
        find.byKey(ForwardRecipientPicker.widerExpanderKey),
        findsNothing,
      );
      expect(find.text('Kesi'), findsOneWidget);
    });

    testWidgets('the chain stays one flat list', (tester) async {
      final cubit = groupedCubit(
        showsChain: true,
        candidates: const [
          ForwardCandidate(
            profile: Profile(id: 'friend', displayName: 'Vadim', myVote: 1),
            involvement: CandidateInvolvement.forwardedByMe,
          ),
        ],
      );
      addTearDown(cubit.close);
      await pumpPicker(tester, cubit: cubit, embedded: true);

      expect(find.text('Vadim'), findsOneWidget);
      expect(
        find.byKey(ForwardRecipientPicker.directSectionKey),
        findsNothing,
      );
      expect(
        find.byKey(ForwardRecipientPicker.throughSectionKey),
        findsNothing,
      );
      expect(
        find.byKey(ForwardRecipientPicker.widerSectionKey),
        findsNothing,
      );
    });

    testWidgets('with everyone in the chain the list still shows them, not '
        '"no contacts" (#252)', (tester) async {
      final cubit = groupedCubit(
        candidates: const [
          ForwardCandidate(
            profile: Profile(id: 'friend', displayName: 'Vadim', myVote: 1),
            involvement: CandidateInvolvement.forwardedByMe,
          ),
        ],
      );
      addTearDown(cubit.close);
      await pumpPicker(tester, cubit: cubit, embedded: true);

      expect(find.text('Vadim'), findsOneWidget);
      expect(find.byKey(ForwardRecipientPicker.chainRowKey), findsOneWidget);
      expect(find.text(_en.forwardEmptyNoContactsTitle), findsNothing);
    });
  });
}
