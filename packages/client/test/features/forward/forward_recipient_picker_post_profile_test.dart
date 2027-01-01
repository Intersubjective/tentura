import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_inbound_source.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/features/forward/ui/widget/per_recipient_note_input.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_info_hint_button.dart';

import 'support/picker_add_person_driver.dart';

import '../../ui/effect/fake_ui_effect_port.dart';
import '../../support/phone_surface.dart';
import '../../support/beacon_create_case_factory.dart';
import 'support/forward_send_form_driver.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  _MockProfileCubit({this.signedIn = false});
  final bool signedIn;
  @override
  ProfileState get state => signedIn
      ? const ProfileState(profile: Profile(id: 'Uviewer000001'))
      : const ProfileState();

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
  Future<void> dispose() async {}
}

/// Cubit with two inbound sources and a recorded send, no network.
class _SendRecordingCubit extends ForwardCubit {
  _SendRecordingCubit()
    : super(
        beaconId: 'B1',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
        clock: () => DateTime.utc(2026, 10, 26, 12),
      );

  int lineageClears = 0;

  @override
  void clearLineageSuggestions() {
    lineageClears++;
    super.clearLineageSuggestions();
  }

  int inboundSourceFetches = 0;
  int forwardCalls = 0;
  List<String>? lastAttributionIds;

  @override
  Future<List<ForwardInboundSource>> fetchInboundSources() async {
    inboundSourceFetches++;
    return [
      ForwardInboundSource(
        edgeId: 'E1',
        senderId: 'S1',
        senderName: 'Sender One',
        createdAt: DateTime.utc(2026),
        isSuggestedSource: true,
      ),
      ForwardInboundSource(
        edgeId: 'E2',
        senderId: 'S2',
        senderName: 'Sender Two',
        createdAt: DateTime.utc(2026),
        isSuggestedSource: false,
      ),
    ];
  }

  @override
  Future<bool> forward({List<String>? attributionParentEdgeIds}) async {
    forwardCalls++;
    lastAttributionIds = attributionParentEdgeIds;
    return true;
  }
}

const _alex = Profile(id: 'u1', displayName: 'Alex', score: 10, rScore: 1);
const _lena = Profile(id: 'u2', displayName: 'Lena', score: 5, rScore: 1);
const _max = Profile(id: 'u3', displayName: 'Max', score: 8, rScore: 1);

/// A null [kind] leaves the beacon unloaded, as in the Post composer.
ForwardState _state(BeaconKind? kind) => ForwardState(
  beaconId: 'B1',
  beacon: kind == null
      ? null
      : Beacon.empty.copyWith(
          id: 'B1',
          title: 'Subject',
          kind: kind,
          viewerCanForward: true,
        ),
  candidates: const [
    ForwardCandidate(profile: _alex),
    ForwardCandidate(profile: _lena),
  ],
  lineageSuggestions: const [
    ForwardCandidate(
      profile: _lena,
      lineageReasonCode: 'prior_forward',
    ),
  ],
  selectedIds: const {'u1'},
  candidatesLoad: const ForwardCandidatesReady(),
);

Future<_SendRecordingCubit> _pump(
  WidgetTester tester,
  BeaconKind? kind, {
  ForwardTargetProfile? copyProfile,
  Beacon? beacon,
  Locale locale = const Locale('en'),
  Set<String>? selectedIds,
  bool isLive = false,
  bool embedded = false,
  bool signedIn = false,
}) async {
  tester.view
    ..physicalSize = const Size(1200, 2400)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final cubit = _SendRecordingCubit();
  addTearDown(cubit.close);
  final state = _state(kind).copyWith(selectedIds: selectedIds ?? {'u1'});
  cubit.emit(beacon == null ? state : state.copyWith(beacon: beacon));
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<ForwardCubit>.value(value: cubit),
          if (embedded)
            BlocProvider<BeaconCreateCubit>(
              create: (_) => BeaconCreateCubit(
                beaconCreateCase: buildBeaconCreateCase(),
                effects: FakeUiEffectPort(),
              ),
            ),
          BlocProvider<ProfileCubit>.value(
            value: _MockProfileCubit(signedIn: signedIn),
          ),
        ],
        child: Scaffold(
          body: ForwardRecipientPicker(
            beaconId: 'B1',
            copyProfile: copyProfile,
            embedded: embedded,
            isLive: isLive,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return cubit;
}

final _canHelp = find.byKey(ForwardRecipientPicker.canHelpSectionKey);

void main() {
  setUp(() {
    GetIt.I
      ..registerSingleton<UiEffectPort>(FakeUiEffectPort())
      ..registerSingleton<InvitationRepository>(_FakeInvitationRepository());
  });

  tearDown(() async {
    await GetIt.I.unregister<InvitationRepository>();
    await GetIt.I.unregister<UiEffectPort>();
  });

  testWidgets('Post subtitle shows two hours remaining and still sends', (
    tester,
  ) async {
    final cubit = await _pump(
      tester,
      BeaconKind.post,
      locale: const Locale('ru'),
      beacon: Beacon.empty.copyWith(
        id: 'B1',
        title: 'Subject',
        kind: BeaconKind.post,
        expiresAt: DateTime.utc(2026, 10, 26, 14),
      ),
    );

    expect(find.text('Subject · осталось 2 ч'), findsOneWidget);
    await sendFromForwardForm(tester);
    expect(cubit.forwardCalls, 1);
    expect(find.byType(AlertDialog), findsNothing);
  });

  for (final status in [
    BeaconStatus.open,
    BeaconStatus.needsMoreHelp,
    BeaconStatus.closed,
  ]) {
    testWidgets('Request subtitle is its title alone when ${status.name}', (
      tester,
    ) async {
      await _pump(
        tester,
        BeaconKind.request,
        locale: const Locale('ru'),
        beacon: Beacon.empty.copyWith(
          id: 'B1',
          title: 'Subject',
          status: status,
        ),
      );
      expect(find.text('Subject'), findsOneWidget);
      expect(find.textContaining('осталось'), findsNothing);
    });
  }

  group('ForwardRecipientPicker for a Request', () {
    testWidgets('puts lineage suggestions under «Can help»', (tester) async {
      await _pump(tester, BeaconKind.request);

      final l10n = lookupL10n(const Locale('en'));
      expect(
        find.descendant(
          of: _canHelp,
          matching: find.text(l10n.forwardSectionCanHelp),
        ),
        findsOneWidget,
      );
      expect(find.text('Lena'), findsOneWidget);
    });

    testWidgets(
      'shared lineage help preserves selection until suggestions are cleared',
      (
        tester,
      ) async {
        const locale = Locale('ru');
        final cubit = await _pump(
          tester,
          BeaconKind.request,
          locale: locale,
          selectedIds: {'u1', 'u2'},
        );
        final l10n = lookupL10n(locale);
        final help =
            '${l10n.beaconLineageForwardSectionTitle}. '
            '${l10n.beaconLineageForwardSectionHelp} '
            '${l10n.beaconLineageAutoSelectHint}';
        final info = find.descendant(
          of: find.byType(TenturaInfoHintButton),
          matching: find.byTooltip(help),
        );
        expect(info, findsOneWidget);
        final dialog = find.byType(AlertDialog);
        expect(find.text(help), findsNothing);
        await tester.tap(info);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: dialog, matching: find.text(help)),
          findsOneWidget,
        );
        await tester.tap(
          find.descendant(of: dialog, matching: find.text(l10n.buttonDismiss)),
        );
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(find.text(help), findsNothing);
        expect(cubit.state.selectedIds, {'u1', 'u2'});
        expect(cubit.lineageClears, 0);

        final heading = find.ancestor(
          of: info,
          matching: _canHelp,
        );
        final hasSharedHeading = find
            .descendant(
              of: heading,
              matching: find.text(
                l10n.forwardSectionCanHelp,
              ),
            )
            .evaluate()
            .length;
        await tester.tap(
          find.byTooltip(l10n.beaconLineageClearSuggestions),
        );
        await tester.pumpAndSettle();
        expect(cubit.lineageClears, 1);
        expect(cubit.state.selectedIds, {'u1'});
        expect(
          hasSharedHeading,
          1,
          reason: 'the shared heading contains the title and help action',
        );
      },
    );

    // Guard: an unloaded beacon with no host profile stays a Request.
    testWidgets('an unloaded beacon keeps «Can help»', (
      tester,
    ) async {
      await _pump(tester, null);

      expect(_canHelp, findsOneWidget);
    });

    testWidgets('title and invite hint speak of the request', (
      tester,
    ) async {
      await _pump(tester, BeaconKind.request);

      expect(find.text('Forward request'), findsOneWidget);
      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.forwardInviteNewPersonHint), findsOneWidget);
      expect(find.text(l10n.forwardInviteNewPersonHintPost), findsNothing);
    });

    testWidgets('asks for attribution when several inbound sources exist', (
      tester,
    ) async {
      final cubit = await _pump(tester, BeaconKind.request);

      await sendFromForwardForm(tester);

      expect(cubit.inboundSourceFetches, 1);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Sender One'), findsOneWidget);
    });

    testWidgets(
      'the form offers one person a note with the hint of the host',
      (
        tester,
      ) async {
        tester.view
          ..physicalSize = const Size(1200, 2400)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final cubit = _SendRecordingCubit();
        addTearDown(cubit.close);
        final state = ForwardState(
          beaconId: 'B1',
          beacon: Beacon.empty.copyWith(
            id: 'B1',
            title: 'Subject',
            kind: BeaconKind.request,
          ),
          candidates: const [
            ForwardCandidate(profile: _alex),
            ForwardCandidate(profile: _lena),
          ],
          selectedIds: const {'u1'},
          candidatesLoad: const ForwardCandidatesReady(),
        );
        cubit.emit(state);
        await tester.pumpWidget(
          MaterialApp(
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
                  beaconId: 'B1',
                  recipientNoteHint: 'Add a note for this person (optional)',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await openForwardSendForm(tester);
        expect(find.byType(PerRecipientNoteInput), findsNothing);
        await openForwardFormNote(tester, 'u1');
        expect(find.byType(PerRecipientNoteInput), findsOneWidget);
        expect(
          find.widgetWithText(
            TextField,
            'Add a note for this person (optional)',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'a note opened in the form takes typing at once (#893)',
      (tester) async {
        tester.view
          ..physicalSize = kPhoneSurface
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final cubit = _SendRecordingCubit();
        addTearDown(cubit.close);
        cubit.emit(
          ForwardState(
            beaconId: 'B1',
            beacon: Beacon.empty.copyWith(
              id: 'B1',
              title: 'Subject',
              kind: BeaconKind.request,
            ),
            candidates: const [ForwardCandidate(profile: _alex)],
            selectedIds: const {'u1'},
            candidatesLoad: const ForwardCandidatesReady(),
          ),
        );
        await tester.pumpWidget(
          // Above the navigator, as in the app: the send form reads it too.
          BlocProvider<ProfileCubit>.value(
            value: _MockProfileCubit(),
            child: MaterialApp(
              locale: const Locale('ru'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              theme: TenturaTheme.light(),
              home: MultiBlocProvider(
                providers: [
                  BlocProvider<ForwardCubit>.value(value: cubit),
                ],
                child: const Scaffold(
                  body: ForwardRecipientPicker(
                    beaconId: 'B1',
                    recipientNoteHint: 'Add a note for this person (optional)',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await openForwardSendForm(tester);
        await openForwardFormNote(tester, 'u1');

        final editor = tester.widget<EditableText>(
          find.descendant(
            of: find.byType(PerRecipientNoteInput),
            matching: find.byType(EditableText),
          ),
        );
        expect(FocusManager.instance.primaryFocus, same(editor.focusNode));
        expect(tester.testTextInput.hasAnyClients, isTrue);
        tester.testTextInput.enterText('author step');
        await tester.pump();
        expect(cubit.state.perRecipientNotes['u1'], 'author step');
      },
    );
  });

  group('ForwardRecipientPicker for a Post', () {
    for (final (label, kind, copy, embedded) in [
      ('the loaded Post', BeaconKind.post, null, false),
      (
        'the Post composer before the beacon loads',
        null,
        ForwardTargetProfile.post,
        true,
      ),
    ]) {
      testWidgets(
        '$label offers Add person alongside publication invitations',
        (tester) async {
          final l10n = lookupL10n(const Locale('en'));
          await _pump(
            tester,
            kind,
            copyProfile: copy,
            embedded: embedded,
            isLive: !embedded,
            signedIn: true,
          );
          expect(
            find.text(l10n.forwardInviteNewPersonHintPost),
            findsOneWidget,
          );
          expect(pickerPublicationInvite(l10n).hitTestable(), findsWidgets);
          expect(pickerAddPerson(l10n).hitTestable(), findsOneWidget);
        },
      );
    }

    // #455: the post's recipient step talked about "this request".
    testWidgets('title and invite hint speak of the post', (tester) async {
      await _pump(tester, BeaconKind.post);

      expect(find.text('Forward chat'), findsOneWidget);
      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.forwardInviteNewPersonHintPost), findsOneWidget);
      expect(find.text(l10n.forwardInviteNewPersonHint), findsNothing);
    });

    testWidgets('the Post composer sets the copy before a beacon is loaded', (
      tester,
    ) async {
      await _pump(
        tester,
        null,
        copyProfile: ForwardTargetProfile.post,
        isLive: true,
      );

      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.forwardInviteNewPersonHintPost), findsOneWidget);
      expect(find.text(l10n.forwardInviteNewPersonHint), findsNothing);
    });

    // #501: the draft of a new Post has no beacon, so the forward state reads
    // as a Request; the host's copyProfile decides.
    testWidgets('the Post composer shows no lineage suggestions', (
      tester,
    ) async {
      await _pump(tester, null, copyProfile: ForwardTargetProfile.post);

      expect(_canHelp, findsNothing);
    });

    testWidgets('hides the lineage suggestions header', (tester) async {
      await _pump(tester, BeaconKind.post);

      expect(_canHelp, findsNothing);
    });

    testWidgets('sends without opening the attribution dialog', (
      tester,
    ) async {
      final cubit = await _pump(tester, BeaconKind.post);

      await sendFromForwardForm(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Sender One'), findsNothing);
      expect(cubit.forwardCalls, 1);
      expect(cubit.lastAttributionIds, isNull);
    });

    testWidgets(
      'the form for a Post offers no personal notes',
      (
        tester,
      ) async {
        tester.view
          ..physicalSize = const Size(1200, 2400)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final cubit = _SendRecordingCubit();
        addTearDown(cubit.close);
        const state = ForwardState(
          beaconId: 'B1',
          candidates: [
            ForwardCandidate(profile: _alex),
            ForwardCandidate(profile: _lena),
            ForwardCandidate(profile: _max),
          ],
          selectedIds: {'u1', 'u2', 'u3'},
          candidatesLoad: ForwardCandidatesReady(),
        );
        cubit.emit(state);
        await tester.pumpWidget(
          MaterialApp(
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
                  beaconId: 'B1',
                  copyProfile: ForwardTargetProfile.post,
                  recipientNoteHint: 'Add a note for this person (optional)',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await openForwardSendForm(tester);
        for (final id in ['u1', 'u2', 'u3']) {
          expect(find.byKey(ForwardSendForm.recipientKey(id)), findsOneWidget);
          expect(find.byKey(ForwardSendForm.noteButtonKey(id)), findsNothing);
        }
        expect(find.byType(PerRecipientNoteInput), findsNothing);
      },
    );
  });
}
