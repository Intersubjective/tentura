import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/forward_band_row.dart';
import 'package:tentura/domain/capability/projection_tier.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/lineage_suggestion_group.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/features/forward/ui/bloc/forward_state.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/forward/ui/widget/forward_scope_links.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';

import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart';
import '../block/support/controllable_block_case.dart';
import '../../support/test_realtime_sync.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

final _todayUtc = DateTime.utc(2026, 8, 14);
final _resumeOn = DateTime.utc(2026, 8, 18);
final _resumeBoundary = DateTime.utc(2026, 8, 14);

ForwardCandidate _candidate({
  required String id,
  CandidateInvolvement involvement = CandidateInvolvement.unseen,
  Availability availability = const Availability(),
  bool reachable = true,
  UserPresenceStatus? presenceStatus,
}) => ForwardCandidate(
  profile: Profile(
    id: id,
    displayName: id,
    score: reachable ? 10 : 0,
    rScore: reachable ? 1 : 0,
    presenceStatus: presenceStatus,
    availability: availability,
  ),
  involvement: involvement,
);

ForwardRecipientCaption? _line({
  required ForwardCandidate candidate,
  ForwardRecipientRowHost host = ForwardRecipientRowHost.pickerStandard,
  String? tierEvidenceLabel,
  DateTime? todayUtc,
}) => forwardRecipientCaption(
  candidate: candidate,
  host: host,
  todayUtc: todayUtc ?? _todayUtc,
  l10n: lookupL10n(const Locale('en')),
  tierEvidenceLabel: tierEvidenceLabel,
);

Future<void> _pumpRecipientRow(
  WidgetTester tester, {
  required ForwardCandidate candidate,
  required bool isSelected,
  required VoidCallback? onToggle,
  VoidCallback? onOpenDetails,
  DateTime? todayUtc,
  ForwardRecipientRowHost host = ForwardRecipientRowHost.pickerStandard,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: BlocProvider<ProfileCubit>.value(
        value: _MockProfileCubit(),
        child: Scaffold(
          body: ForwardRecipientRow(
            host: host,
            candidate: candidate,
            isSelected: isSelected,
            onToggle: onToggle,
            onOpenDetails: onOpenDetails,
            todayUtc: todayUtc ?? _todayUtc,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapRowCheckbox(
  WidgetTester tester,
  String candidateId,
) async {
  await tester.tap(
    find.byKey(TestIds.key(TestIds.forwardRecipientCheckbox(candidateId))),
  );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en');
  });

  group('ForwardRecipientRowHost', () {
    test('lineagePreview does not show availability', () {
      final candidate = _candidate(
        id: 'paused',
        availability: Availability(
          resumeOn: _resumeOn,
        ),
      );
      final line = _line(
        candidate: candidate,
        host: ForwardRecipientRowHost.lineagePreview,
      );
      expect(line?.text, isNot(contains('Not taking requests')));
    });

    test('host inventory is exactly the hosts that render rows (#453)', () {
      expect(
        ForwardRecipientRowHost.values.map((h) => h.name),
        unorderedEquals(<String>[
          'pickerStandard',
          'pickerLineage',
          'pickerBand',
          'lineagePreview',
        ]),
      );
    });

    for (final host in ForwardRecipientRowHost.values.where(
      (h) => h != ForwardRecipientRowHost.lineagePreview,
    )) {
      test('$host shows paused availability for unseen', () {
        final line = _line(
          candidate: _candidate(
            id: 'p',
            availability: Availability(resumeOn: _resumeOn),
          ),
          host: host,
        );
        expect(line?.text, startsWith('Not taking requests until'));
      });
    }
  });

  group('row precedence', () {
    test('tier evidence stands alone', () {
      final line = _line(
        candidate: _candidate(id: 'u'),
        tierEvidenceLabel: 'Band evidence',
      );
      expect(line?.text, 'Band evidence');
    });

    test('an available direct contact has no caption', () {
      expect(_line(candidate: _candidate(id: 'u')), isNull);
      expect(
        _line(
          candidate: _candidate(
            id: 'u',
            presenceStatus: UserPresenceStatus.online,
            availability: const Availability(isLimited: true),
          ),
        ),
        isNull,
        reason: 'presence and "limited" belong to the person card',
      );
    });

    test('not reachable wins over pause', () {
      final line = _line(
        candidate: _candidate(
          id: 'u',
          reachable: false,
          availability: Availability(resumeOn: _resumeOn),
        ),
      );
      expect(line?.text, lookupL10n(const Locale('en')).personReachNeither);
    });

    test('the viewer’s own forward reports how far it got', () {
      const sent = ForwardCandidate(
        profile: Profile(id: 'u', displayName: 'U', score: 1, rScore: 1),
        involvement: CandidateInvolvement.forwardedByMe,
      );
      expect(
        _line(candidate: sent)?.text,
        'In the chain · from you, not read',
      );
      expect(
        _line(candidate: sent.copyWith(recipientReadAt: _todayUtc))?.text,
        'In the chain · from you, read',
      );
      expect(
        _line(
          candidate: sent.copyWith(
            recipientReadAt: _todayUtc,
            hasOnwardChild: true,
          ),
        )?.text,
        'In the chain · from you, forwarded on',
      );
    });

    test('a forward from someone else is just "in the chain"', () {
      final line = _line(
        candidate: _candidate(
          id: 'u',
          involvement: CandidateInvolvement.forwarded,
        ),
      );
      expect(line?.text, 'In the chain');
    });

    test('author label wins over pause', () {
      final line = _line(
        candidate: _candidate(
          id: 'u',
          involvement: CandidateInvolvement.author,
          availability: Availability(resumeOn: _resumeOn),
        ),
      );
      expect(
        line?.status,
        lookupL10n(const Locale('en')).forwardAuthor,
      );
    });

    test('declined label wins over pause', () {
      final line = _line(
        candidate: _candidate(
          id: 'u',
          involvement: CandidateInvolvement.declined,
          availability: Availability(resumeOn: _resumeOn),
        ),
      );
      expect(
        line?.status,
        lookupL10n(const Locale('en')).forwardDeclined,
      );
    });

    test('helpOffered label wins over pause', () {
      final line = _line(
        candidate: _candidate(
          id: 'u',
          involvement: CandidateInvolvement.helpOffered,
          availability: Availability(resumeOn: _resumeOn),
        ),
      );
      expect(
        line?.status,
        lookupL10n(const Locale('en')).forwardHelpOffered,
      );
    });

    test('withdrawn label wins over pause', () {
      final line = _line(
        candidate: _candidate(
          id: 'u',
          involvement: CandidateInvolvement.withdrawn,
          availability: Availability(resumeOn: _resumeOn),
        ),
      );
      expect(
        line?.status,
        lookupL10n(const Locale('en')).forwardWithdrawn,
      );
    });

    test('forwardedByMe label wins over pause', () {
      final line = _line(
        candidate: _candidate(
          id: 'u',
          involvement: CandidateInvolvement.forwardedByMe,
          availability: Availability(resumeOn: _resumeOn),
        ),
      );
      expect(
        line?.status,
        lookupL10n(const Locale('en')).forwardInChain,
      );
    });
  });

  group('selection policy', () {
    test('paused unseen cannot be newly selected', () {
      final candidate = _candidate(
        id: 'p',
        availability: Availability(resumeOn: _resumeOn),
      );
      expect(candidate.canForwardToOn(_todayUtc), isFalse);
      expect(
        forwardRecipientCheckboxEnabled(
          candidate: candidate,
          todayUtc: _todayUtc,
          isSelected: false,
        ),
        isFalse,
      );
    });

    test('selected paused row can deselect', () {
      final candidate = _candidate(
        id: 'p',
        availability: Availability(resumeOn: _resumeOn),
      );
      expect(
        forwardRecipientCheckboxEnabled(
          candidate: candidate,
          todayUtc: _todayUtc,
          isSelected: true,
        ),
        isTrue,
      );
    });

    test('open unseen can be selected', () {
      final candidate = _candidate(id: 'o');
      expect(candidate.canForwardToOn(_todayUtc), isTrue);
      expect(
        forwardRecipientCheckboxEnabled(
          candidate: candidate,
          todayUtc: _todayUtc,
          isSelected: false,
        ),
        isTrue,
      );
    });
  });

  group('UTC resume boundary', () {
    final boundaryCandidate = _candidate(
      id: 'boundary',
      availability: Availability(resumeOn: _resumeBoundary),
    );
    final dayBeforeResume = DateTime.utc(2026, 8, 13);

    test('checkbox policy flips on resume day without using process clock', () {
      expect(
        forwardRecipientCheckboxEnabled(
          candidate: boundaryCandidate,
          todayUtc: dayBeforeResume,
          isSelected: false,
        ),
        isFalse,
      );
      expect(
        forwardRecipientCheckboxEnabled(
          candidate: boundaryCandidate,
          todayUtc: _resumeBoundary,
          isSelected: false,
        ),
        isTrue,
      );
    });

    test('line policy shows pause before resume day and relation after', () {
      final pausedLine = _line(
        candidate: boundaryCandidate,
        todayUtc: dayBeforeResume,
      );
      expect(pausedLine?.text, startsWith('Not taking requests until'));

      expect(
        _line(candidate: boundaryCandidate, todayUtc: _resumeBoundary),
        isNull,
      );
    });
  });

  group('paused row interaction', () {
    const pausedId = 'paused-user';

    testWidgets(
      'selected paused identity tap toggles without opening details',
      (
        tester,
      ) async {
        var taps = 0;
        var opens = 0;
        await _pumpRecipientRow(
          tester,
          candidate: _candidate(
            id: pausedId,
            availability: Availability(resumeOn: _resumeOn),
          ),
          isSelected: true,
          onToggle: () => taps++,
          onOpenDetails: () => opens++,
        );

        await tester.tap(
          find.byKey(TestIds.key(TestIds.forwardRecipient(pausedId))),
        );
        await tester.pump();

        expect(taps, 1);
        expect(opens, 0);
      },
    );

    testWidgets('selected paused checkbox deselects exactly once', (
      tester,
    ) async {
      var taps = 0;
      await _pumpRecipientRow(
        tester,
        candidate: _candidate(
          id: pausedId,
          availability: Availability(resumeOn: _resumeOn),
        ),
        isSelected: true,
        onToggle: () => taps++,
        onOpenDetails: () {},
      );

      await _tapRowCheckbox(tester, pausedId);
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('unselected paused row tap invokes no callback', (
      tester,
    ) async {
      var taps = 0;
      await _pumpRecipientRow(
        tester,
        candidate: _candidate(
          id: pausedId,
          availability: Availability(resumeOn: _resumeOn),
        ),
        isSelected: false,
        onToggle: () => taps++,
      );

      await tester.tap(
        find.byKey(TestIds.key(TestIds.forwardRecipient(pausedId))),
      );
      await tester.pump();

      expect(taps, 0);
    });

    testWidgets('an unselected paused person has no checkbox at all', (
      tester,
    ) async {
      await _pumpRecipientRow(
        tester,
        candidate: _candidate(
          id: pausedId,
          availability: Availability(resumeOn: _resumeOn),
        ),
        isSelected: false,
        onToggle: () {},
      );

      expect(
        find.byKey(TestIds.key(TestIds.forwardRecipientCheckbox(pausedId))),
        findsNothing,
      );
    });

    testWidgets(
      'enabled checkbox tap toggles without opening details',
      (tester) async {
        var taps = 0;
        var opens = 0;
        await _pumpRecipientRow(
          tester,
          candidate: _candidate(id: 'available-user'),
          isSelected: false,
          onToggle: () => taps++,
          onOpenDetails: () => opens++,
        );

        await _tapRowCheckbox(tester, 'available-user');
        await tester.pump();

        expect(taps, 1);
        expect(opens, 0);
      },
    );
  });

  group('ForwardScopeLinks.preferredHeight', () {
    test('at default scale is at least buttonHeight', () {
      final tt = TenturaTokens.light;
      final height = ForwardScopeLinks.preferredHeight(
        tt,
        TextScaler.noScaling,
      );
      expect(height, greaterThanOrEqualTo(tt.buttonHeight));
    });

    test('grows with textScaler so content fits', () {
      final tt = TenturaTokens.light;
      final atDefault = ForwardScopeLinks.preferredHeight(
        tt,
        TextScaler.noScaling,
      );
      final atLarge = ForwardScopeLinks.preferredHeight(
        tt,
        const TextScaler.linear(1.5),
      );
      expect(atLarge, greaterThan(atDefault));
      final metadata = TenturaTheme.light().textTheme.bodySmall;
      final fontSize = metadata?.fontSize ?? fail('Metadata needs a font size');
      final height = metadata?.height ?? fail('Metadata needs a line height');
      final line = 1.5 * fontSize * height;
      final need = 2 * tt.rowGap + line + tt.iconTextGap + 2;
      expect(atLarge, greaterThanOrEqualTo(need));
    });

    testWidgets('builds inside preferredHeight without overflow', (
      tester,
    ) async {
      final flutterError = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = flutterError.add;
      addTearDown(() => FlutterError.onError = oldHandler);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
            ),
            child: child!,
          ),
          home: Builder(
            builder: (context) {
              final tt = context.tt;
              final height = ForwardScopeLinks.preferredHeight(
                tt,
                MediaQuery.textScalerOf(context),
              );
              return Scaffold(
                body: SizedBox(
                  height: height,
                  width: 400,
                  child: ForwardScopeLinks(
                    activeFilter: ForwardFilter.alreadyInvolved,
                    counts: const ForwardScopeCounts(unseen: 3, involved: 5),
                    onScopeChanged: (_) {},
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        flutterError.where(
          (e) => e.exceptionAsString().contains('overflowed'),
        ),
        isEmpty,
      );
      expect(find.textContaining('Already involved'), findsOneWidget);
    });
  });

  group('widget hosts', () {
    testWidgets('pickerStandard shows paused label', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: BlocProvider<ProfileCubit>.value(
            value: _MockProfileCubit(),
            child: Scaffold(
              body: ForwardRecipientRow(
                host: ForwardRecipientRowHost.pickerStandard,
                candidate: _candidate(
                  id: 'Paused User',
                  availability: Availability(resumeOn: _resumeOn),
                ),
                isSelected: false,
                onToggle: () {},
                todayUtc: _todayUtc,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Not taking requests until'),
        findsOneWidget,
      );
    });

    testWidgets('lineagePreview hides availability', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: BlocProvider<ProfileCubit>.value(
            value: _MockProfileCubit(),
            child: Scaffold(
              body: ForwardRecipientRow(
                host: ForwardRecipientRowHost.lineagePreview,
                candidate: _candidate(
                  id: 'Paused User',
                  availability: Availability(resumeOn: _resumeOn),
                ),
                isSelected: false,
                onToggle: null,
                todayUtc: _todayUtc,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Not taking requests until'),
        findsNothing,
      );
    });
  });

  group('ForwardCase band exclusion', () {
    tearDown(() async {
      if (GetIt.I.isRegistered<ContactNameStore>()) {
        await GetIt.I.unregister<ContactNameStore>();
      }
      if (GetIt.I.isRegistered<CapabilityRepositoryPort>()) {
        await GetIt.I.unregister<CapabilityRepositoryPort>();
      }
    });

    test('removes paused candidates preserving band order', () async {
      final band = [
        ForwardBandRow(
          userId: 'open',
          rank: 0,
          rowTier: ProjectionTier.ownOutcome,
        ),
        ForwardBandRow(
          userId: 'paused',
          rank: 1,
          rowTier: ProjectionTier.ownOutcome,
        ),
        ForwardBandRow(
          userId: 'ghost',
          rank: 2,
          rowTier: ProjectionTier.ownOutcome,
        ),
      ];
      final candidates = [
        Profile(
          id: 'open',
          displayName: 'Open',
          score: 10,
          rScore: 1,
        ),
        Profile(
          id: 'paused',
          displayName: 'Paused',
          score: 20,
          rScore: 1,
          availability: Availability(resumeOn: _resumeOn),
        ),
      ];
      final harness = await _buildForwardCaseHarness(
        band: band,
        candidates: candidates,
      );

      final load = await harness.forwardCase.loadForwardCandidates(
        beaconId: 'beacon-1',
      );

      expect(load.band.map((r) => r.userId).toList(), ['open', 'ghost']);
      expect(load.band.map((r) => r.rank).toList(), [0, 2]);
    });
  });

  group('the viewer’s own forward can be edited or cancelled', () {
    const sent = ForwardCandidate(
      profile: Profile(id: 'sent-user', displayName: 'Sent User'),
      involvement: CandidateInvolvement.forwardedByMe,
      forwardEdgeId: 'edge-1',
    );

    test('only until the recipient acted on it', () {
      expect(sent.canManageMyForward, isTrue);
      expect(sent.copyWith(forwardEdgeId: null).canManageMyForward, isFalse);
      expect(sent.copyWith(hasOnwardChild: true).canManageMyForward, isFalse);
      expect(
        sent.copyWith(recipientDeclined: true).canManageMyForward,
        isFalse,
      );
      expect(
        sent.copyWith(recipientReadAt: _todayUtc).canManageMyForward,
        isFalse,
      );
    });
  });
}

class _BandFilterForwardRepository implements ForwardRepository {
  _BandFilterForwardRepository(this.candidates);

  final List<Profile> candidates;
  final _forwardChanges = StreamController<String>.broadcast();

  @override
  Stream<String> get forwardChanges => _forwardChanges.stream;

  @override
  Future<Iterable<Profile>> fetchForwardCandidates({
    String context = '',
  }) async => candidates;

  @override
  Future<BeaconInvolvementData> fetchBeaconInvolvement({
    required String beaconId,
  }) async => (
    beacon: Beacon.empty.copyWith(id: beaconId),
    forwardedToIds: <String>{},
    helpOfferedIds: <String>{},
    withdrawnIds: <String>{},
    declinedOfferIds: <String>{},
    rejectedIds: <String>{},
    watchingIds: <String>{},
    onwardForwarderIds: <String>{},
    myForwardedRecipientNotes: <String, String>{},
    myForwardedRecipientEdgeIds: <String, String>{},
    myForwardedRecipientReadAts: <String, DateTime?>{},
    myForwardedRecipientHasOnwardChild: <String, bool>{},
    myForwardedRecipientRejected: <String, bool>{},
  );

  @override
  Future<LineageForwardSuggestions> fetchLineageForwardSuggestions({
    required String beaconId,
  }) async => const LineageForwardSuggestions(
    sourceBeaconId: '',
    rootBeaconId: '',
    suggestedNote: '',
    suggestions: [],
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> dispose() => _forwardChanges.close();
}

class _FakeCapabilityBandRepo implements CapabilityRepositoryPort {
  _FakeCapabilityBandRepo(this.band);

  final List<ForwardBandRow> band;

  @override
  Future<List<ForwardBandRow>> fetchForwardContext({
    required String beaconId,
    String? context,
  }) async => band;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ProfileRepoForBand implements ProfileRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFactCards implements BeaconFactCardRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<
  ({
    ForwardCase forwardCase,
    ContactNameStore store,
  })
>
_buildForwardCaseHarness({
  required List<ForwardBandRow> band,
  required List<Profile> candidates,
}) async {
  final authLocal = StreamingAuthLocal('viewer');
  final contactsRepo = FakeContactsRepository();
  final store = ContactNameStore();
  GetIt.I.registerSingleton<ContactNameStore>(store);
  GetIt.I.registerSingleton<CapabilityRepositoryPort>(
    _FakeCapabilityBandRepo(band),
  );
  final contactsCase = ContactsCase(
    contactsRepo,
    buildTestAuthCase(authLocal, EmptyAuthRemote()),
    store,
    buildTestRealtimeSync().case_,
    env: const Env(),
    logger: Logger('test'),
  );
  contactsRepo.fetchMineHandler = () async => {};
  final syncReady = contactsRepo.nextSync();
  authLocal.emit('viewer');
  await syncReady;
  await Future<void>.delayed(Duration.zero);

  final forwardCase = ForwardCase(
    _BandFilterForwardRepository(candidates),
    authLocal,
    _FakeFactCards(),
    _ProfileRepoForBand(),
    contactsCase,
    noopBlockCase(),
    clock: () => _todayUtc,
  );
  return (forwardCase: forwardCase, store: store);
}
