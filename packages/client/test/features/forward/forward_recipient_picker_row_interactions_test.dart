import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/domain/entity/lineage_suggestion_group.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/forward_candidate_context/domain/entity/candidate_connection_context.dart';
import 'package:tentura/features/forward_candidate_context/domain/port/forward_candidate_context_repository_port.dart';
import 'package:tentura/features/forward_candidate_context/domain/use_case/load_forward_candidate_context_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart' as dates;
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import '../../support/phone_surface.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _FakeContextRepo implements ForwardCandidateContextRepositoryPort {
  @override
  Future<CandidateConnectionContext> load({
    required String candidateId,
    required String context,
  }) async => const CandidateConnectionContext(
    status: CandidateConnectionContextStatus.unavailable,
    nodes: [],
  );
}

ForwardCandidate _candidate({
  required String id,
  required String name,
  ForwardReach? reach,
  DateTime? joinedAt,
  int myVote = 0,
  Set<String> capabilitySlugs = const {},
}) => ForwardCandidate(
  profile: Profile(
    id: id,
    displayName: name,
    score: 10,
    rScore: 1,
    myVote: myVote,
    joinedAt: joinedAt,
    subjectExplicitlyTrustsViewer: true,
    sharesActiveContext: true,
  ),
  reach: reach ?? const ForwardReach(kind: ForwardReachKind.wider),
  topCapabilities: capabilitySlugs.toList(),
);

Future<void> _pumpRow(
  WidgetTester tester, {
  required ForwardCandidate candidate,
  ForwardRecipientRowHost host = ForwardRecipientRowHost.pickerStandard,
  VoidCallback? onToggle,
  VoidCallback? onOpenDetails,
  Set<String> requiredCapabilitySlugs = const {},
  Locale locale = const Locale('en'),
  bool peopleTagsEnabled = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: BlocProvider<ProfileCubit>.value(
        value: _MockProfileCubit(),
        child: Scaffold(
          body: ForwardRecipientRow(
            host: host,
            candidate: candidate,
            isSelected: false,
            onToggle: onToggle,
            onOpenDetails: onOpenDetails,
            requiredCapabilitySlugs: requiredCapabilitySlugs,
            peopleTagsEnabled: peopleTagsEnabled,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    GetIt.I.registerSingleton<LoadForwardCandidateContextCase>(
      LoadForwardCandidateContextCase(
        _FakeContextRepo(),
      ),
    );
  });

  tearDownAll(GetIt.I.reset);

  for (final language in ['en', 'ru']) {
    testWidgets(
      'forward read tooltip date copy includes the locale-preferred time ($language)',
      (tester) async {
        final read = DateTime(2026, 1, 1, 0, 1);
        final locale = Locale(language);
        await _pumpRow(
          tester,
          locale: locale,
          candidate: _candidate(id: 'u1', name: 'Alex').copyWith(
            involvement: CandidateInvolvement.forwardedByMe,
            recipientReadAt: read.toUtc(),
          ),
        );
        final date = dates.formatDateWithYearAndTime(
          read.toUtc(),
          locale: language,
        );
        expect(
          find.byTooltip(lookupL10n(locale).forwardStatusSeenAt(date)),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('a needed capability has a star, tooltip and spoken hint', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    const capability = CapabilityTag.tools;
    final label = capability.labelOf(l10n);
    final match = l10n.forwardRecipientCapabilityMatchesNeed;
    final candidate = _candidate(
      id: 'u1',
      name: 'Алекс',
      capabilitySlugs: {capability.slug},
    );

    await _pumpRow(
      tester,
      locale: locale,
      candidate: candidate.copyWith(
        lineageGroup: LineageSuggestionGroup.involved,
        lineageReasonCode: 'lineageReasonHelpedBefore',
      ),
      requiredCapabilitySlugs: {capability.slug},
    );
    final badge = find.text(l10n.beaconLineageForwardBadge);
    final reason = find.text(l10n.lineageReasonHelpedBefore);
    expect(badge, findsOneWidget);
    expect(
      find.descendant(
        of: find.ancestor(of: badge, matching: find.byType(TenturaToneChip)),
        matching: find.byIcon(Icons.history),
      ),
      findsOneWidget,
    );
    expect(reason, findsOneWidget);
    expect(
      tester.getTopLeft(reason).dy,
      greaterThan(tester.getTopLeft(badge).dy),
    );
    expect(find.text('★ $label'), findsOneWidget);
    expect(find.byTooltip(match), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('$match: $label'), findsOneWidget);
  });

  testWidgets('a capability outside the needs is spoken as its plain label', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    const capability = CapabilityTag.transport;
    final label = capability.labelOf(l10n);

    await _pumpRow(
      tester,
      locale: locale,
      candidate: _candidate(
        id: 'u1',
        name: 'Алекс',
        capabilitySlugs: {capability.slug},
      ),
      requiredCapabilitySlugs: {CapabilityTag.tools.slug},
    );
    expect(find.text(label), findsOneWidget);
    expect(find.textContaining('★'), findsNothing);
    expect(
      find.byTooltip(l10n.forwardRecipientCapabilityMatchesNeed),
      findsNothing,
    );
    expect(find.text(l10n.beaconLineageForwardBadge), findsNothing);
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel(label), findsOneWidget);
  });

  testWidgets('pickerStandard: name tap toggles without opening details', (
    tester,
  ) async {
    var toggles = 0;
    var opens = 0;
    await _pumpRow(
      tester,
      candidate: _candidate(id: 'u1', name: 'Alex'),
      onToggle: () => toggles++,
      onOpenDetails: () => opens++,
    );

    await tester.tap(find.text('Alex'));
    await tester.pump();

    expect(toggles, 1);
    expect(opens, 0);
  });

  testWidgets('pickerStandard: avatar tap opens details without toggling', (
    tester,
  ) async {
    var toggles = 0;
    var opens = 0;
    await _pumpRow(
      tester,
      candidate: _candidate(id: 'u1', name: 'Alex'),
      onToggle: () => toggles++,
      onOpenDetails: () => opens++,
    );

    await tester.tap(find.byType(SelfAwareAvatar));
    await tester.pump();

    expect(opens, 1);
    expect(toggles, 0);
  });

  testWidgets('pickerStandard: info button opens details', (tester) async {
    var opens = 0;
    await _pumpRow(
      tester,
      candidate: _candidate(id: 'u1', name: 'Alex'),
      onOpenDetails: () => opens++,
    );

    await tester.tap(
      find.byKey(TestIds.key(TestIds.forwardRecipientDetails('u1'))),
    );
    await tester.pump();

    expect(opens, 1);
  });

  testWidgets('pickerStandard: mouse hover on name shows reason card', (
    tester,
  ) async {
    await _pumpRow(
      tester,
      candidate: _candidate(
        id: 'u1',
        name: 'Alex',
        reach: const ForwardReach(kind: ForwardReachKind.wider),
      ),
    );

    final center = tester.getCenter(find.text('Alex'));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: center);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(find.text('Distant connection'), findsWidgets);
    expect(
      find.byKey(const Key('forward.picker.hover.card.u1')),
      findsOneWidget,
    );
  });

  testWidgets('pickerStandard: touch pointer does not show hover card', (
    tester,
  ) async {
    await _pumpRow(
      tester,
      candidate: _candidate(id: 'u1', name: 'Alex'),
    );

    final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
    await gesture.moveTo(tester.getCenter(find.text('Alex')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(
      find.byKey(const Key('forward.picker.hover.card.u1')),
      findsNothing,
    );
  });

  testWidgets('375x667 RU: secondary click opens the person menu only', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    var opens = 0;
    var toggles = 0;
    await _pumpRow(
      tester,
      locale: locale,
      candidate: _candidate(id: 'u1', name: 'Алекс'),
      onToggle: () => toggles++,
      onOpenDetails: () => opens++,
    );

    await tester.tap(
      find.text('Алекс'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(opens, 0, reason: 'The secondary click belongs to the person menu');
    expect(toggles, 0);
    expect(find.text(lookupL10n(locale).peopleTagsAddToTag), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('secondary click opens details when the person menu is off', (
    tester,
  ) async {
    var opens = 0;
    await _pumpRow(
      tester,
      candidate: _candidate(id: 'u1', name: 'Alex'),
      onOpenDetails: () => opens++,
      peopleTagsEnabled: false,
    );

    await tester.tap(
      find.text('Alex'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();

    expect(opens, 1);
  });

  testWidgets('pickerBand: row tap still opens details only', (tester) async {
    var toggles = 0;
    var opens = 0;
    await _pumpRow(
      tester,
      host: ForwardRecipientRowHost.pickerBand,
      candidate: _candidate(id: 'u1', name: 'Alex'),
      onToggle: () => toggles++,
      onOpenDetails: () => opens++,
    );

    await tester.tap(find.byKey(TestIds.key(TestIds.forwardRecipient('u1'))));
    await tester.pump();

    expect(opens, 1);
    expect(toggles, 0);
  });

  testWidgets('375x667 RU: details tooltip on info button', (tester) async {
    await usePhoneSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: BlocProvider<ProfileCubit>.value(
          value: _MockProfileCubit(),
          child: Scaffold(
            body: ForwardRecipientRow(
              host: ForwardRecipientRowHost.pickerStandard,
              candidate: _candidate(id: 'u1', name: 'Алекс'),
              isSelected: false,
              onToggle: () {},
              onOpenDetails: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Подробнее'), findsOneWidget);
  });
}
