import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/forward_band_row.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/availability_line.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../block/support/controllable_block_case.dart';
import '../contacts/contacts_case_test.dart';

const _ru = Locale('ru');
const _en = Locale('en');
const _eyeLabel = 'Видит вас через сеть';
const _bondCopy = 'Вместе в запросе';
final _today = DateTime.utc(2026, 12);

const _viewerOnly = Profile(id: 'UviewerOnly1', displayName: 'Анна', score: 1);
const _subjectOnly = Profile(
  id: 'UsubjectOnl1',
  displayName: 'Борис',
  rScore: 1,
);
const _neither = Profile(id: 'Uneither0001', displayName: 'Вера');
const _bond = Profile(
  id: 'Ubond0000001',
  displayName: 'Глеб',
  sharesActiveContext: true,
);
final _unreachableCopy = {
  _viewerOnly: 'Не видит вас',
  _subjectOnly: 'Вы не видите этого человека',
  _neither: 'Вы не видите друг друга',
};
final _reachCopy = {..._unreachableCopy, _bond: _bondCopy};

class _ProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => const Stream<ProfileState>.empty();
}

class _UnusedBeaconRepository extends Fake implements BeaconRepository {}

class _UnusedFactCards extends Fake implements BeaconFactCardRepository {}

ForwardRecipientLine2 _line(
  ForwardCandidate candidate, {
  Locale locale = _ru,
  String? tier,
  bool exploration = false,
}) => computeForwardRecipientLine2(
  candidate: candidate,
  host: exploration
      ? ForwardRecipientRowHost.pickerBand
      : ForwardRecipientRowHost.pickerStandard,
  todayUtc: _today,
  l10n: lookupL10n(locale),
  locale: locale,
  tierEvidenceLabel: tier,
  showPresenceLine: !exploration,
);

ForwardCubit _cubitWith(
  List<ForwardCandidate> candidates, {
  List<ForwardBandRow> band = const [],
}) {
  final cubit = ForwardCubit(
    beaconId: '',
    embedded: true,
    debugSkipInitialLoad: true,
    debugInitialState: ForwardState(
      beacon: Beacon.empty,
      candidates: candidates,
      candidatesLoad: const ForwardCandidatesReady(),
      band: band,
    ),
    effects: FakeUiEffectPort(),
  );
  addTearDown(cubit.close);
  return cubit;
}

Future<void> _pumpPicker(
  WidgetTester tester,
  ForwardCubit cubit, {
  Locale locale = _ru,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.3),
        ),
        child: child!,
      ),
      home: MultiBlocProvider(
        providers: [
          BlocProvider<ForwardCubit>.value(value: cubit),
          BlocProvider<ProfileCubit>.value(value: _ProfileCubit()),
        ],
        child: const Scaffold(
          body: ForwardRecipientPicker(beaconId: '', embedded: true),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _row(Profile profile) => find.ancestor(
  of: find.text(profile.displayName),
  matching: find.byType(ForwardRecipientRow),
);

Future<void> _revealRow(WidgetTester tester, Profile profile) async {
  await tester.scrollUntilVisible(
    find.text(profile.displayName),
    100,
    maxScrolls: 8,
    scrollable: find
        .descendant(
          of: find.byType(ForwardRecipientPicker),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  expect(_row(profile), findsOneWidget);
}

bool _rowShows(Profile profile, String copy) => find
    .descendant(of: _row(profile), matching: find.text(copy))
    .evaluate()
    .isNotEmpty;

String _rowSemantics(WidgetTester tester, Profile profile) {
  final row = find.bySemanticsIdentifier(TestIds.forwardRecipient(profile.id));
  expect(row, findsOneWidget);
  final labels = <String>[];
  void collect(SemanticsNode node) {
    labels.add(node.label);
    node.visitChildren((child) {
      collect(child);
      return true;
    });
  }

  collect(tester.getSemantics(row));
  return labels.join('\n');
}

Map<String, dynamic> _wireProfile(Profile profile) => {
  '__typename': 'v2_user',
  'id': profile.id,
  'displayName': profile.displayName,
  'handle': null,
  'description': '',
  'my_vote': 0,
  'trusts_viewer': false,
  'is_mutual_friend': false,
  'mutual_since': null,
  'shares_active_context': profile.sharesActiveContext,
  'image': null,
  'scores': [
    {'src_score': profile.rScore, 'dst_score': profile.score},
  ],
  'user_presence': null,
  'user_availability': null,
  'forward_reach': null,
};

Future<ForwardCubit> _loadPickerFromWire(List<WireSent> sent) async {
  final auth = StreamingAuthLocal();
  final names = ContactNameStore();
  final contactsRepo = FakeContactsRepository()
    ..fetchMineHandler = () async => {};
  final realtime = buildTestRealtimeSync();
  final contacts = ContactsCase(
    contactsRepo,
    buildTestAuthCase(auth, EmptyAuthRemote()),
    names,
    realtime.case_,
    env: const Env(),
    logger: Logger('ForwardPickerDirectionalReachTest'),
  );
  addTearDown(() async {
    await contacts.dispose();
    await names.dispose();
  });
  final contactsReady = contactsRepo.nextSync();
  auth.emit('Uviewer00001');
  await contactsReady.timeout(const Duration(seconds: 10));

  late ForwardCubit cubit;
  await withRemoteWire(
    {
      'ForwardCandidatesFetch': {
        '__typename': 'query_root',
        'forwardCandidates': _reachCopy.keys.map(_wireProfile).toList(),
      },
    },
    sent,
    (remote) async {
      final useCase = ForwardCase(
        ForwardRepository(remote, _UnusedBeaconRepository(), realtime.port),
        auth,
        _UnusedFactCards(),
        ProfileRepository(remote),
        contacts,
        noopBlockCase(),
      );
      cubit = ForwardCubit(
        beaconId: '',
        forwardCase: useCase,
        embedded: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.stream
          .firstWhere(
            (state) => state.candidatesLoad is! ForwardCandidatesLoading,
          )
          .timeout(const Duration(seconds: 15));
    },
  );
  return cubit;
}

Map<String, dynamic> _arb(Locale locale) =>
    jsonDecode(File('l10n/app_${locale.languageCode}.arb').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  testWidgets(
    'phone picker explains visibility for candidates loaded from GraphQL',
    (
      tester,
    ) async {
      final sent = <WireSent>[];
      final cubit = (await tester.runAsync(() => _loadPickerFromWire(sent)))!;
      expect(
        sent.map((request) => request.operationName),
        contains('ForwardCandidatesFetch'),
      );
      expect(cubit.state.candidatesLoad, isA<ForwardCandidatesReady>());
      await usePhoneSurface(tester);
      await _pumpPicker(tester, cubit);

      final copyByName = <String, (bool, bool)>{};
      for (final entry in _reachCopy.entries) {
        final profile = entry.key;
        await _revealRow(tester, profile);
        expect(tester.takeException(), isNull);
        copyByName[profile.displayName] = (
          _rowShows(profile, entry.value),
          _rowShows(profile, 'Недоступен'),
        );
      }
      final checkbox = find.byKey(
        TestIds.key(TestIds.forwardRecipientCheckbox(_bond.id)),
      );
      await tester.ensureVisible(checkbox);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();
      expect(cubit.state.selectedIds, {_bond.id});
      expect(tester.takeException(), isNull);
      expect(copyByName, {
        for (final profile in _reachCopy.keys)
          profile.displayName: (true, false),
      });
    },
  );

  test(
    'each visibility direction and shared Request has its own status and tone',
    () {
      final statuses = [
        for (final profile in _reachCopy.keys)
          _line(ForwardCandidate(profile: profile)),
      ];
      expect(
        statuses
            .map((line) => (line.relationLabel, line.relationTone))
            .toList(),
        [
          for (final copy in _unreachableCopy.values)
            (copy, TenturaTone.neutral),
          (_bondCopy, TenturaTone.info),
        ],
      );
    },
  );

  test(
    'involvement outranks visibility and visibility outranks tier evidence',
    () {
      final ru = lookupL10n(_ru);
      const unseen = ForwardCandidate(profile: _viewerOnly);
      for (final (involvement, label) in [
        (CandidateInvolvement.author, ru.forwardAuthor),
        (CandidateInvolvement.declined, ru.forwardDeclined),
      ]) {
        final line = _line(unseen.copyWith(involvement: involvement));
        expect(line.relationLabel, label, reason: involvement.name);
      }

      final helped = _line(
        unseen.copyWith(involvement: CandidateInvolvement.helpOffered),
      );
      final withTier = _line(unseen, tier: 'Suggested for transport');
      expect(
        (
          helped.relationLabel,
          withTier.relationLabel,
          withTier.tierEvidenceLabel,
        ),
        (ru.forwardHelpOffered, _unreachableCopy[_viewerOnly], null),
      );
    },
  );

  testWidgets(
    'Request members keep server, pause and tier explanations ahead of shared context',
    (tester) async {
      final ru = lookupL10n(_ru);
      const member = ForwardCandidate(profile: _bond);
      final withServerReach = _line(
        member.copyWith(
          reach: const ForwardReach(
            kind: ForwardReachKind.sharedRequest,
            sharedRequest: (id: 'request', title: 'Переезд'),
          ),
        ),
      );
      final resumeOn = _today.add(const Duration(days: 1));
      final paused = _line(
        member.copyWith(
          profile: _bond.copyWith(
            availability: Availability(resumeOn: resumeOn),
          ),
        ),
      );
      final withTier = _line(member, tier: 'Рекомендация');
      expect(
        withServerReach.relationLabel,
        ru.forwardReachSharedRequest('Переезд'),
      );
      expect(
        paused.presenceOrAvailabilityLine,
        ru.availabilityPausedUntil(availabilityWhenLabel(ru, resumeOn, _today)),
      );
      expect(withTier.tierEvidenceLabel, 'Рекомендация');
      expect(paused.relationLabel, isNull);
      expect(withTier.relationLabel, isNull);

      final renderToday = availabilityTodayUtc();
      final renderResumeOn = renderToday.add(const Duration(days: 1));
      final pausedProfile = _bond.copyWith(
        availability: Availability(resumeOn: renderResumeOn),
      );
      final cubit = _cubitWith([
        member.copyWith(profile: pausedProfile),
      ]);
      await usePhoneSurface(tester);
      await _pumpPicker(tester, cubit);

      final pauseCopy = ru.availabilityPausedUntil(
        availabilityWhenLabel(ru, renderResumeOn, renderToday),
      );
      expect(_row(pausedProfile), findsOneWidget);
      expect(
        find.descendant(
          of: _row(pausedProfile),
          matching: find.text(pauseCopy, findRichText: true).hitTestable(),
        ),
        findsOneWidget,
      );
      expect(_rowShows(pausedProfile, _bondCopy), isFalse);
      expect(_rowShows(pausedProfile, ru.forwardFilterUnseen), isFalse);
      expect(tester.takeException(), isNull);

      // The control without a higher-priority explanation must show the bond.
      expect(_line(member).relationLabel, _bondCopy);
    },
  );

  test(
    'Post members remain eligible for invitations regardless of visibility',
    () {
      final reachLabels = {lookupL10n(_ru).notReachable, ..._reachCopy.values};

      List<String> visibleLabels(ForwardRecipientLine2 line) => [
        if (!line.suppressed) ...[
          ?line.relationLabel,
          ?line.tierEvidenceLabel,
          ?line.presenceOrAvailabilityLine,
        ],
      ];

      for (final profile in _unreachableCopy.keys) {
        final member = ForwardCandidate(
          profile: profile,
          isBudPostMember: true,
        );
        final mutualMember = member.copyWith(
          profile: profile.copyWith(score: 1, rScore: 1),
        );
        expect(member.canForwardToOn(_today), isTrue);
        final labels = visibleLabels(_line(member));
        expect(
          labels.where(reachLabels.contains),
          isEmpty,
          reason: profile.displayName,
        );
        expect(
          labels,
          visibleLabels(_line(mutualMember)),
          reason: profile.displayName,
        );
      }

      expect(
        [
          for (final profile in _unreachableCopy.keys)
            _line(ForwardCandidate(profile: profile)).relationLabel,
        ],
        _unreachableCopy.values.toList(),
        reason:
            'People outside the Post still need their visibility explanation.',
      );
    },
  );

  testWidgets(
    'exploration rows explain blocked forwarding while shared context stays quiet',
    (
      tester,
    ) async {
      final cubit = _cubitWith(
        const [
          ForwardCandidate(profile: _viewerOnly),
          ForwardCandidate(profile: _bond),
        ],
        band: const [
          ForwardBandRow(userId: 'UviewerOnly1', isExploration: true),
          ForwardBandRow(userId: 'Ubond0000001', isExploration: true),
        ],
      );
      await usePhoneSurface(tester);
      await _pumpPicker(tester, cubit);

      expect(_row(_viewerOnly), findsOneWidget);
      expect(_row(_bond), findsOneWidget);
      expect(_rowShows(_bond, _bondCopy), isFalse);
      expect(_rowShows(_bond, lookupL10n(_ru).forwardFilterUnseen), isFalse);
      expect(_rowShows(_viewerOnly, _unreachableCopy[_viewerOnly]!), isTrue);
    },
  );

  testWidgets('picker semantics announce each row’s visibility explanation', (
    tester,
  ) async {
    final cubit = _cubitWith(const [
      ForwardCandidate(profile: _viewerOnly),
      ForwardCandidate(profile: _bond),
    ]);
    await usePhoneSurface(tester);
    await _pumpPicker(tester, cubit);

    final viewerOnly = _rowSemantics(tester, _viewerOnly);
    final bond = _rowSemantics(tester, _bond);
    expect(viewerOnly, isNot(contains(_eyeLabel)));
    expect(bond, isNot(contains(_eyeLabel)));
    expect(
      (
        viewerOnly.contains(_unreachableCopy[_viewerOnly]!),
        bond.contains(_bondCopy),
      ),
      (true, true),
      reason: 'Row labels were "$viewerOnly" and "$bond".',
    );
  });

  testWidgets('picker avatars omit the network eye announcement and tooltip', (
    tester,
  ) async {
    const peer = Profile(
      id: 'Upeer0000001',
      displayName: 'Дина',
      score: 1,
      rScore: 1,
    );
    final cubit = _cubitWith(const [ForwardCandidate(profile: peer)]);
    await usePhoneSurface(tester);
    await _pumpPicker(tester, cubit);

    expect(_row(peer), findsOneWidget);
    expect(
      (
        find.byTooltip(_eyeLabel).evaluate().isNotEmpty,
        _rowSemantics(tester, peer).contains(_eyeLabel),
      ),
      (false, false),
    );
  });

  test('production sources do not reference the retired picker eye key', () {
    final generatedL10n = RegExp(r'^lib/ui/l10n/l10n(?:_\w+)?\.dart$');
    final eyeKey = RegExp(r'\bforwardPickerContactEyeTooltip\b');
    final references = [
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') &&
            !generatedL10n.hasMatch(file.path) &&
            eyeKey.hasMatch(file.readAsStringSync()))
          file.path,
    ]..sort();
    expect(references, isEmpty);
  });

  testWidgets(
    'English picker uses four distinct translated visibility labels',
    (tester) async {
      final cubit = _cubitWith([
        for (final profile in _reachCopy.keys)
          ForwardCandidate(profile: profile),
      ]);
      await usePhoneSurface(tester);
      await _pumpPicker(tester, cubit, locale: _en);
      final generic = lookupL10n(_en).notReachable;
      final labels = {
        for (final profile in _reachCopy.keys)
          profile: _line(
            ForwardCandidate(profile: profile),
            locale: _en,
          ).relationLabel,
      };
      expect(labels.values.toSet(), hasLength(_reachCopy.length));
      expect(
        labels.values,
        everyElement(allOf(isA<String>(), isNotEmpty, isNot(generic))),
      );

      final ru = _arb(_ru);
      final en = _arb(_en);
      for (final entry in _reachCopy.entries) {
        final translations = [
          for (final resource in ru.entries)
            if (resource.value == entry.value) en[resource.key],
        ];
        final label = labels[entry.key]!;
        expect(
          translations,
          contains(label),
          reason: 'English translation of ${entry.value}',
        );
        await _revealRow(tester, entry.key);
        expect(
          _rowShows(entry.key, label),
          isTrue,
          reason: entry.key.displayName,
        );
      }
    },
  );
}
