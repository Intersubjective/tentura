import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/unsaved_changes_guard_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/context/data/repository/context_repository.dart';
import 'package:tentura/features/context/domain/entity/context_entity.dart';
import 'package:tentura/features/context/ui/bloc/context_cubit.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/beacon_create_case_factory.dart';
import '../auth/auth_test_helpers.dart';
import '../block/support/controllable_block_case.dart';
import '../contacts/contacts_case_test.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fake_beacon_ports.dart';

class _ContextRepositoryFake extends Fake implements ContextRepository {
  @override
  Stream<RepositoryEvent<ContextEntity>> get changes =>
      const Stream<RepositoryEvent<ContextEntity>>.empty();

  @override
  Future<Iterable<String>> fetch({bool fromCache = true}) async => [];
}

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
  Future<void> dispose() async {}
}

class _NeverLoadingForwardRepository implements ForwardRepository {
  @override
  Stream<String> get forwardChanges => const Stream<String>.empty();

  @override
  Future<Iterable<Profile>> fetchForwardCandidates({String context = ''}) =>
      Completer<Iterable<Profile>>().future;

  @override
  Future<BeaconInvolvementData> fetchBeaconInvolvement({
    required String beaconId,
  }) => Completer<BeaconInvolvementData>().future;

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProfileRepository implements ProfileRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBeaconFactCardRepository implements BeaconFactCardRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ForwardCase _buildForwardCase(ContactNameStore store) {
  final authLocal = StreamingAuthLocal();
  final contactsCase = ContactsCase(
    FakeContactsRepository(),
    buildTestAuthCase(authLocal, EmptyAuthRemote()),
    store,
    buildTestRealtimeSync().case_,
    env: const Env(),
    logger: Logger('test'),
  );
  return ForwardCase(
    _NeverLoadingForwardRepository(),
    authLocal,
    _FakeBeaconFactCardRepository(),
    _FakeProfileRepository(),
    contactsCase,
    noopBlockCase(),
  );
}

class _NavRouter extends Mock implements StackRouter {
  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => true;
}

/// Draft store whose every create commits a draft carrying the submitted
/// title, and whose answer can be lost on the way back (the draft id then
/// never reaches the client).
class _DraftStore extends FakeBeaconWritePort {
  bool answersLost = false;
  int createAttempts = 0;

  @override
  Future<Beacon> create(Beacon fields, {bool draft = false}) async {
    createAttempts++;
    beacon = beacon.copyWith(
      id: 'draft-$createAttempts',
      title: fields.title,
      description: fields.description,
      needs: fields.needs,
      status: BeaconStatus.draft,
    );
    if (answersLost) throw Exception('response lost');
    createdFields.add(fields);
    return beacon;
  }
}

class _LeaveGuard implements UnsavedChangesGuardPort {
  final _dirty = <Object>{};
  bool get dirty => _dirty.isNotEmpty;

  @override
  void setDirty(Object owner, bool dirty) {
    if (dirty) {
      _dirty.add(owner);
    } else {
      _dirty.remove(owner);
    }
  }

  @override
  void resetForTest() => _dirty.clear();
}

const _title = 'Need a piano moved';
const _description = 'Two flights of stairs, this weekend.';

void main() {
  late BeaconCreateCubit createCubit;
  late ContextCubit contextCubit;
  late _DraftStore store;

  setUp(() {
    final names = ContactNameStore();
    store = _DraftStore();
    GetIt.I
      ..registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'))
      ..registerSingleton<UiEffectPort>(FakeUiEffectPort())
      ..registerSingleton<ContactNameStore>(names)
      ..registerSingleton<ForwardCase>(_buildForwardCase(names))
      ..registerSingleton<InvitationRepository>(_FakeInvitationRepository());
    contextCubit = ContextCubit(
      authCase: buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote()),
      contextRepository: _ContextRepositoryFake(),
      effects: FakeUiEffectPort(),
    );
    createCubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(beacons: store),
      effects: FakeUiEffectPort(),
    )..setAutosaveContext('');
  });

  tearDown(() async {
    await createCubit.close();
    await contextCubit.close();
    await GetIt.I.reset();
  });

  /// Opens the editor as a route pushed over a host page, so one pop of the
  /// whole flow lands back on the host.
  Future<void> openEditor(
    WidgetTester tester, {
    String initialTab = '',
    String draftId = '',
    String editId = '',
    BeaconCreateCubit? cubit,
    Locale locale = const Locale('en'),
  }) async {
    final router = _NavRouter();
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (homeContext) => TextButton(
            onPressed: () => Navigator.of(homeContext).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => RouterScope(
                  controller: router,
                  stateHash: 0,
                  inheritableObserversBuilder: () => const [],
                  child: StackRouterScope(
                    controller: router,
                    stateHash: 0,
                    child: MultiBlocProvider(
                      providers: [
                        BlocProvider<ContextCubit>.value(value: contextCubit),
                        BlocProvider<BeaconCreateCubit>.value(
                          value: cubit ?? createCubit,
                        ),
                        BlocProvider<ProfileCubit>.value(
                          value: _MockProfileCubit(),
                        ),
                      ],
                      child: BeaconCreateScreen(
                        initialTab: initialTab,
                        draftId: draftId,
                        editId: editId,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('open-editor'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-editor'));
    await _settle(tester);
    expect(find.byType(BeaconCreateScreen), findsOneWidget);
  }

  Finder topBarIcon(IconData icon) => find.descendant(
    of: find.byType(TenturaTopBar),
    matching: find.byIcon(icon),
  );

  void typeContent() => createCubit
    ..setTitle(_title)
    ..setDescription(_description);

  /// Types into the form fields, as the user does; the autosave debounce
  /// (one second) has not elapsed when this returns.
  Future<void> typeIntoForm(WidgetTester tester) async {
    await tester.enterText(find.byType(TextFormField).at(0), _title);
    await tester.enterText(find.byType(TextFormField).at(1), _description);
    await tester.pump();
  }

  group('Request exit follows the last successful draft save', () {
    Future<_LeaveGuard> openAndSave(WidgetTester tester) async {
      final guard = _LeaveGuard();
      GetIt.I.registerSingleton<UnsavedChangesGuardPort>(guard);
      await openEditor(tester);
      await typeIntoForm(tester);
      expect(guard.dirty, isTrue);
      await createCubit.saveDraft(context: '', showMessage: false);
      await tester.pump();
      expect(store.createdFields.single.description, _description);
      return guard;
    }

    for (final (label, systemBack) in [('toolbar', false), ('system', true)]) {
      testWidgets('a saved draft exits on $label Back without asking again', (
        tester,
      ) async {
        final guard = await openAndSave(tester);
        final dirtyAfterSave = guard.dirty;
        if (systemBack) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(topBarIcon(Icons.arrow_back));
        }
        await _settle(tester);
        await _drainAutosave(tester);

        expect(dirtyAfterSave, isFalse, reason: 'browser guard after save');
        expect(find.byType(TenturaConfirmDialog), findsNothing);
        expect(find.text('open-editor'), findsOneWidget);
      });
    }

    testWidgets(
      'Back leaves an edit of a live Request and keeps a saved draft',
      (
        tester,
      ) async {
        const liveId = 'published-request';
        store.beacon = Beacon.empty.copyWith(
          id: liveId,
          title: _title,
          description: _description,
          status: BeaconStatus.open,
        );
        final editing = BeaconCreateCubit(
          beaconCreateCase: buildBeaconCreateCase(beacons: store),
          effects: FakeUiEffectPort(),
          editBeaconIdToLoad: liveId,
        );
        addTearDown(editing.close);
        await openEditor(tester, editId: liveId, cubit: editing);
        expect(find.text('Save changes'), findsOneWidget);
        expect(find.text(_description), findsOneWidget);
        await tester.enterText(
          find.byType(TextFormField).at(1),
          'Uncommitted live edit',
        );
        await tester.pump();
        await tester.tap(topBarIcon(Icons.arrow_back));
        await _settle(tester);
        expect(find.byType(TenturaConfirmDialog), findsNothing);
        expect(find.text('open-editor'), findsOneWidget);
        expect(store.beacon.description, _description);
        expect(store.updatedFields, isEmpty);

        await openAndSave(tester);
        await tester.tap(topBarIcon(Icons.arrow_back));
        await _settle(tester);
        await _drainAutosave(tester);
        expect(find.byType(TenturaConfirmDialog), findsNothing);
        expect(find.text('open-editor'), findsOneWidget);
        expect(store.createdFields.single.description, _description);
      },
    );

    testWidgets('a later edit asks once and becomes the baseline when kept', (
      tester,
    ) async {
      final guard = await openAndSave(tester);
      const revised = 'Three flights of stairs, next weekend.';
      await tester.enterText(find.byType(TextFormField).at(1), revised);
      await tester.pump();
      expect(guard.dirty, isTrue);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(TenturaConfirmDialog), findsOneWidget);
      expect(find.text('Keep this draft?'), findsOneWidget);
      await tester.tap(find.text('Keep draft'));
      await _settle(tester);
      expect(find.byType(TenturaConfirmDialog), findsNothing);
      expect(find.text('open-editor'), findsOneWidget);
      expect(store.beacon.description, revised);
      expect(guard.dirty, isFalse);

      final savedId = createCubit.state.draftId!;
      final reopened = BeaconCreateCubit(
        beaconCreateCase: buildBeaconCreateCase(beacons: store),
        effects: FakeUiEffectPort(),
        draftBeaconIdToLoad: savedId,
      );
      addTearDown(reopened.close);
      await openEditor(tester, draftId: savedId, cubit: reopened);
      expect(find.text(revised), findsOneWidget);
      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);
      await _drainAutosave(tester);
      expect(find.byType(TenturaConfirmDialog), findsNothing);
      expect(find.text('open-editor'), findsOneWidget);
    });

    testWidgets('a refused update keeps the editor and browser guard dirty', (
      tester,
    ) async {
      final guard = await openAndSave(tester);
      const revised = 'Bring a trolley for the stairs.';
      await tester.enterText(find.byType(TextFormField).at(1), revised);
      await tester.pump();
      store.updateDraftError = Exception('draft write refused');
      await createCubit.saveDraft(context: '', showMessage: false);
      await tester.pump();
      expect(store.beacon.description, _description);
      final dirtyAfterFailure = createCubit.hasUnpersistedEdits;
      final guardAfterFailure = guard.dirty;

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);
      await _drainAutosave(tester);
      expect(find.byType(TenturaConfirmDialog), findsOneWidget);
      expect(find.text(revised), findsOneWidget);
      expect(dirtyAfterFailure, isTrue);
      expect(guardAfterFailure, isTrue);
    });
  });

  group('Request editor «✕» on the recipients step', () {
    testWidgets(
      'exits the whole create flow back to where the user started in one tap',
      (tester) async {
        typeContent();
        await openEditor(tester, initialTab: kBeaconCreateTabRecipients);
        expect(find.text('Recipients'), findsWidgets);

        await tester.tap(topBarIcon(Icons.close));
        await _settle(tester);

        expect(find.byType(BeaconCreateScreen), findsNothing);
        expect(find.text('open-editor'), findsOneWidget);
      },
    );

    testWidgets(
      'flushes the draft with the current content before leaving, even when '
      'the draft id never reached the client',
      (tester) async {
        typeContent();
        store.answersLost = true;
        await openEditor(tester, initialTab: kBeaconCreateTabRecipients);
        expect(createCubit.state.draftId, isNull);
        final attemptsBeforeClose = store.createAttempts;

        store.answersLost = false;
        await tester.tap(topBarIcon(Icons.close));
        await _settle(tester);

        expect(store.createAttempts, greaterThan(attemptsBeforeClose));
        expect(store.createdFields.last.title, _title);
        expect(store.createdFields.last.description, _description);
        expect(find.byType(BeaconCreateScreen), findsNothing);
      },
    );

    testWidgets(
      'is also offered when the recipients step opened after a failed '
      'delivery left no draft to pick recipients for',
      (tester) async {
        typeContent();
        store.answersLost = true;
        await openEditor(tester, initialTab: kBeaconCreateTabRecipients);
        expect(
          find.byKey(const Key('BeaconCreate.RecipientsRetry')),
          findsOneWidget,
        );

        await tester.tap(topBarIcon(Icons.close));
        await _settle(tester);

        expect(find.byType(BeaconCreateScreen), findsNothing);
        expect(find.text('open-editor'), findsOneWidget);
      },
    );

    testWidgets('keeps «←» as one step back to the info step', (tester) async {
      typeContent();
      await openEditor(tester, initialTab: kBeaconCreateTabRecipients);
      expect(topBarIcon(Icons.close), findsOneWidget);

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);

      expect(find.byType(BeaconCreateScreen), findsOneWidget);
      expect(find.text('Recipients'), findsNothing);
      expect(find.text('open-editor'), findsNothing);
    });

    testWidgets('has an accessible, localized label in English and Russian', (
      tester,
    ) async {
      typeContent();
      await openEditor(tester, initialTab: kBeaconCreateTabRecipients);
      final enLabel = tester
          .getSemantics(
            find.ancestor(
              of: topBarIcon(Icons.close),
              matching: find.byType(IconButton),
            ),
          )
          .label;
      expect(enLabel, 'Close');
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: topBarIcon(Icons.close),
                matching: find.byType(IconButton),
              ),
            )
            .tooltip,
        'Close',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await openEditor(
        tester,
        initialTab: kBeaconCreateTabRecipients,
        locale: const Locale('ru'),
      );
      final ruLabel = tester
          .getSemantics(
            find.ancestor(
              of: topBarIcon(Icons.close),
              matching: find.byType(IconButton),
            ),
          )
          .label;
      expect(ruLabel, 'Закрыть');
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: topBarIcon(Icons.close),
                matching: find.byType(IconButton),
              ),
            )
            .tooltip,
        'Закрыть',
      );
    });
  });

  // Issue #428: on the info step «←» and «✕» both left the editor with no
  // visible difference. The info step now has ONE exit, «←», which asks
  // «Keep draft» / «Discard» when the form holds content. The recipients step
  // keeps #265's «←» (one step back) + «✕» (exit the flow, keep the draft).
  group('Request editor info step has a single exit (#428)', () {
    testWidgets('shows only the back arrow, no close control', (tester) async {
      typeContent();
      await openEditor(tester);

      expect(topBarIcon(Icons.arrow_back), findsOneWidget);
      expect(topBarIcon(Icons.close), findsNothing);
      await _drainAutosave(tester);
    });

    testWidgets(
      '«←» with typed content asks Keep draft or Discard and stays in the '
      'editor until answered',
      (tester) async {
        await openEditor(tester);
        await typeIntoForm(tester);

        await tester.tap(topBarIcon(Icons.arrow_back));
        await _settle(tester);

        expect(find.text('Keep draft'), findsOneWidget);
        expect(find.text('Discard'), findsOneWidget);
        expect(find.byType(BeaconCreateScreen), findsOneWidget);
        expect(find.text('open-editor'), findsNothing);
        await _drainAutosave(tester);
      },
    );

    testWidgets('the system back gesture asks the same question', (
      tester,
    ) async {
      await openEditor(tester);
      await typeIntoForm(tester);

      await tester.binding.handlePopRoute();
      await _settle(tester);

      expect(find.text('Keep draft'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);
      expect(find.byType(BeaconCreateScreen), findsOneWidget);
      await _drainAutosave(tester);
    });

    testWidgets(
      'Keep draft exits the flow in one go and flushes the not-yet-autosaved '
      'content to the draft store',
      (tester) async {
        await openEditor(tester);
        await typeIntoForm(tester);
        expect(store.createdFields, isEmpty);

        await tester.tap(topBarIcon(Icons.arrow_back));
        await _settle(tester);
        await tester.tap(find.text('Keep draft'));
        await _settle(tester);

        expect(store.createdFields, isNotEmpty);
        expect(store.createdFields.last.title, _title);
        expect(store.createdFields.last.description, _description);
        expect(store.deletedIds, isEmpty);
        expect(find.byType(BeaconCreateScreen), findsNothing);
        expect(find.text('open-editor'), findsOneWidget);
      },
    );

    testWidgets(
      'Discard exits the flow and leaves no draft behind',
      (tester) async {
        await openEditor(tester);
        await typeIntoForm(tester);

        await tester.tap(topBarIcon(Icons.arrow_back));
        await _settle(tester);
        await tester.tap(find.text('Discard'));
        await _settle(tester);
        // A draft autosave may have created while the question was open must
        // be gone again; ids are draft-1..draft-N in create order.
        expect(
          store.deletedIds,
          containsAll(<String>[
            for (var i = 1; i <= store.createAttempts; i++) 'draft-$i',
          ]),
        );
        final attemptsAfterDiscard = store.createAttempts;
        await tester.pump(const Duration(seconds: 2));
        await _settle(tester);
        expect(store.createAttempts, attemptsAfterDiscard);
        expect(find.byType(BeaconCreateScreen), findsNothing);
        expect(find.text('open-editor'), findsOneWidget);
      },
    );

    testWidgets('Discard deletes the draft autosave had already created', (
      tester,
    ) async {
      await openEditor(tester);
      await typeIntoForm(tester);
      await createCubit.flushAutosave();
      await _settle(tester);
      final savedId = createCubit.state.draftId;
      expect(savedId, isNotNull);
      expect(store.deletedIds, isEmpty);

      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Bring one more trolley.',
      );
      await tester.pump();
      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);
      await tester.tap(find.text('Discard'));
      await _settle(tester);

      expect(store.deletedIds, [savedId]);
      expect(find.byType(BeaconCreateScreen), findsNothing);
      expect(find.text('open-editor'), findsOneWidget);
    });

    testWidgets('an empty form leaves on «←» at once, without asking and '
        'without saving', (tester) async {
      await openEditor(tester);

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);

      expect(find.text('Keep draft'), findsNothing);
      expect(find.text('Discard'), findsNothing);
      expect(store.createAttempts, 0);
      expect(find.byType(BeaconCreateScreen), findsNothing);
      expect(find.text('open-editor'), findsOneWidget);
    });

    testWidgets('the question is localized in Russian', (tester) async {
      await openEditor(tester, locale: const Locale('ru'));
      await typeIntoForm(tester);

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);

      expect(find.text('Сохранить черновик'), findsOneWidget);
      expect(find.text('Удалить черновик'), findsOneWidget);
      expect(find.text('Keep draft'), findsNothing);
      expect(find.text('Discard'), findsNothing);
      expect(find.byType(BeaconCreateScreen), findsOneWidget);
      await _drainAutosave(tester);
    });

    testWidgets('re-opening the editor restores the draft kept on «←»', (
      tester,
    ) async {
      await openEditor(tester);
      await typeIntoForm(tester);
      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);
      await tester.tap(find.text('Keep draft'));
      await _settle(tester);
      final savedId = createCubit.state.draftId;
      expect(savedId, isNotNull);

      final reopened = BeaconCreateCubit(
        beaconCreateCase: buildBeaconCreateCase(beacons: store),
        effects: FakeUiEffectPort(),
        draftBeaconIdToLoad: savedId,
      );
      addTearDown(reopened.close);
      await tester.pumpWidget(const SizedBox.shrink());
      await openEditor(tester, draftId: savedId!, cubit: reopened);

      expect(reopened.state.title, _title);
      expect(reopened.state.description, _description);
      expect(find.text(_title), findsOneWidget);
      expect(find.text(_description), findsOneWidget);
    });
  });

  // Issue #607: «Keep draft» was offered for any non-empty title, but
  // autosave keeps a draft only once the title is long enough and (for a
  // standalone request) there is a description, so a short draft was quietly
  // lost. Such a form now asks Discard / Keep editing instead.
  group('Request editor «←» with nothing a draft would keep (#607)', () {
    Future<void> typeTitleOnly(WidgetTester tester, String title) async {
      await tester.enterText(find.byType(TextFormField).at(0), title);
      await tester.pump();
    }

    testWidgets('a title too short to save does not offer Keep draft', (
      tester,
    ) async {
      await openEditor(tester);
      await typeTitleOnly(tester, 'ab');
      await tester.enterText(find.byType(TextFormField).at(1), _description);
      await tester.pump();

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);

      expect(find.text('Keep draft'), findsNothing);
      expect(find.text('Keep editing'), findsOneWidget);
      expect(find.text('Discard'), findsOneWidget);
      expect(find.byType(BeaconCreateScreen), findsOneWidget);
      await _drainAutosave(tester);
    });

    testWidgets('a title with no description does not offer Keep draft', (
      tester,
    ) async {
      await openEditor(tester);
      await typeTitleOnly(tester, _title);

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);

      expect(find.text('Keep draft'), findsNothing);
      expect(find.text('Keep editing'), findsOneWidget);
      expect(find.byType(BeaconCreateScreen), findsOneWidget);
      await _drainAutosave(tester);
    });

    testWidgets('Keep editing stays in the editor with the text intact', (
      tester,
    ) async {
      await openEditor(tester);
      await typeTitleOnly(tester, 'ab');

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);
      await tester.tap(find.text('Keep editing'));
      await _settle(tester);

      expect(find.byType(BeaconCreateScreen), findsOneWidget);
      expect(find.text('open-editor'), findsNothing);
      expect(createCubit.state.title, 'ab');
      await _drainAutosave(tester);
    });

    testWidgets('Discard leaves the flow and writes nothing', (tester) async {
      await openEditor(tester);
      await typeTitleOnly(tester, 'ab');

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);
      await tester.tap(find.text('Discard'));
      await _settle(tester);

      expect(store.createAttempts, 0);
      expect(find.byType(BeaconCreateScreen), findsNothing);
      expect(find.text('open-editor'), findsOneWidget);
    });

    testWidgets('the question is localized in Russian', (tester) async {
      await openEditor(tester, locale: const Locale('ru'));
      await typeTitleOnly(tester, 'ab');

      await tester.tap(topBarIcon(Icons.arrow_back));
      await _settle(tester);

      expect(find.text('Продолжить редактирование'), findsOneWidget);
      expect(find.text('Не сохранять'), findsOneWidget);
      expect(find.text('Сохранить черновик'), findsNothing);
      expect(find.text('Keep editing'), findsNothing);
      await _drainAutosave(tester);
    });
  });

  // Issue #625: Draft menu › Delete request deleted the draft but left the
  // editor open; autosave then wrote to the deleted id, and the cubit's
  // NavigateBack re-entered «←» and asked «Keep this draft?».
  group('Draft menu › Delete request (#625)', () {
    late FakeUiEffectPort effects;
    late BeaconCreateCubit cubit;

    setUp(() {
      effects = FakeUiEffectPort();
      cubit = BeaconCreateCubit(
        beaconCreateCase: buildBeaconCreateCase(beacons: store),
        effects: effects,
      )..setAutosaveContext('');
    });

    tearDown(() => cubit.close());

    final draftMenu = find.descendant(
      of: find.byType(TenturaTopBar),
      matching: find.byIcon(Icons.more_vert),
    );

    int writes() =>
        store.createAttempts +
        store.updatedDraftFields.length +
        store.updatedFields.length;

    /// Opens the editor on a draft autosave has already created, with a
    /// further edit still waiting on the autosave debounce.
    Future<String> openSavedDraftWithPendingEdit(WidgetTester tester) async {
      await openEditor(tester, cubit: cubit);
      // Like the app's effect handler: NavigateBack maybePops the top route.
      final sub = effects.effects.listen((effect) {
        if (effect is NavigateBack) {
          tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
        }
      });
      addTearDown(sub.cancel);
      await typeIntoForm(tester);
      await cubit.flushAutosave();
      await _settle(tester);
      final savedId = cubit.state.draftId;
      expect(savedId, isNotNull);
      await tester.enterText(
        find.byType(TextFormField).at(0),
        '$_title soon',
      );
      await tester.pump();
      return savedId!;
    }

    Future<void> deleteFromDraftMenu(WidgetTester tester) async {
      await tester.tap(draftMenu);
      await _settle(tester);
      await tester.tap(find.text('Delete request'));
      await _settle(tester);
      expect(find.text('Delete draft?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await _settle(tester);
    }

    testWidgets('deletes the draft and closes the editor without asking '
        '«Keep this draft?»', (tester) async {
      final savedId = await openSavedDraftWithPendingEdit(tester);

      await deleteFromDraftMenu(tester);

      expect(store.deletedIds, [savedId]);
      expect(find.text('Keep this draft?'), findsNothing);
      expect(find.text('Keep draft'), findsNothing);
      expect(find.byType(BeaconCreateScreen), findsNothing);
      expect(find.text('open-editor'), findsOneWidget);
      await _drainAutosave(tester);
    });

    testWidgets('no autosave reaches the server after the delete', (
      tester,
    ) async {
      final savedId = await openSavedDraftWithPendingEdit(tester);
      final writesBeforeDelete = writes();

      // Short pumps: the edit must still sit on the 1 s autosave debounce
      // when the delete is confirmed.
      await tester.tap(draftMenu);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Delete request'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Delete draft?'), findsOneWidget);
      expect(writes(), writesBeforeDelete, reason: 'edit still pending');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await _settle(tester);
      expect(store.deletedIds, [savedId]);
      await _drainAutosave(tester);

      expect(writes(), writesBeforeDelete);
    });

    testWidgets('cancelling the confirmation keeps the editor and the draft', (
      tester,
    ) async {
      final savedId = await openSavedDraftWithPendingEdit(tester);

      await tester.tap(draftMenu);
      await _settle(tester);
      await tester.tap(find.text('Delete request'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await _settle(tester);

      expect(store.deletedIds, isEmpty);
      expect(find.byType(BeaconCreateScreen), findsOneWidget);
      expect(cubit.state.draftId, savedId);
      await _drainAutosave(tester);
    });
  });

  group('Draft restoration after exiting the recipients step', () {
    testWidgets(
      're-opening after leaving from the recipients step restores the draft',
      (tester) async {
        typeContent();
        await openEditor(tester, initialTab: kBeaconCreateTabRecipients);
        await tester.tap(topBarIcon(Icons.close));
        await _settle(tester);
        final savedId = createCubit.state.draftId;
        expect(savedId, isNotNull);

        final reopened = BeaconCreateCubit(
          beaconCreateCase: buildBeaconCreateCase(beacons: store),
          effects: FakeUiEffectPort(),
          draftBeaconIdToLoad: savedId,
        );
        addTearDown(reopened.close);
        await tester.pumpWidget(const SizedBox.shrink());
        await openEditor(tester, draftId: savedId!, cubit: reopened);

        expect(reopened.state.title, _title);
        expect(reopened.state.description, _description);
        expect(find.text(_title), findsOneWidget);
        expect(find.text(_description), findsOneWidget);
      },
    );
  });
}

/// Lets cubit futures, route transitions and post-frame callbacks run without
/// waiting on the never-resolving forward band.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Runs out the cubit's 1 s autosave debounce so no Timer is left pending
/// when a test ends while the editor (or its exit question) is still open.
Future<void> _drainAutosave(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await _settle(tester);
}
