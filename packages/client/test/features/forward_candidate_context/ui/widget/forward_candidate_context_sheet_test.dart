import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/domain/entity/lineage_suggestion_group.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward_candidate_context/domain/entity/candidate_connection_context.dart';
import 'package:tentura/features/forward_candidate_context/domain/port/forward_candidate_context_repository_port.dart';
import 'package:tentura/features/forward_candidate_context/domain/use_case/load_forward_candidate_context_case.dart';
import 'package:tentura/features/forward_candidate_context/ui/widget/forward_candidate_context_sheet.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/avatar_rating_paints.dart';
import '../../../../support/phone_surface.dart';

final class _Repository implements ForwardCandidateContextRepositoryPort {
  final responses = <Future<CandidateConnectionContext> Function()>[];
  int calls = 0;

  @override
  Future<CandidateConnectionContext> load({
    required String candidateId,
    required String context,
  }) {
    final response = responses[calls];
    calls++;
    return response();
  }
}

final class _MutableForwardCubit extends ForwardCubit {
  _MutableForwardCubit({required ForwardState initialState})
    : super(
        beaconId: initialState.beaconId,
        context: initialState.context,
        debugSkipInitialLoad: true,
        debugInitialState: initialState,
        effects: UiEffectBus(),
      );

  void removeCandidate() {
    emit(state.copyWith(candidates: const []));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Repository repository;
  late ForwardCubit forwardCubit;

  setUp(() {
    repository = _Repository();
  });

  tearDown(() async {
    if (!forwardCubit.isClosed) await forwardCubit.close();
    await GetIt.I.reset();
  });

  ForwardCandidate candidate({
    bool direct = false,
    String description = 'Builds bridges between teams.',
    ForwardReach? reach,
    DateTime? joinedAt,
  }) => ForwardCandidate(
    profile: Profile(
      id: 'U2',
      displayName: 'Alice',
      description: description,
      myVote: direct ? 1 : 0,
      subjectExplicitlyTrustsViewer: direct,
      score: direct ? 50 : 1,
      rScore: direct ? 0 : 1,
      joinedAt: joinedAt,
    ),
    reach: reach,
    lineageGroup: LineageSuggestionGroup.involved,
    lineageReasonCode: 'lineageReasonHelpedBefore',
  );

  Future<void> pumpHost(
    WidgetTester tester,
    ForwardCandidate value, {
    ThemeData? theme,
    Size size = const Size(390, 844),
    bool viewerIsAuthor = false,
    Locale locale = const Locale('en'),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    GetIt.I.registerSingleton<LoadForwardCandidateContextCase>(
      LoadForwardCandidateContextCase(
        repository,
      ),
    );
    forwardCubit = _MutableForwardCubit(
      initialState: ForwardState(
        beaconId: 'B1',
        context: 'personal',
        beacon: Beacon.empty.copyWith(id: 'B1'),
        candidates: [value],
        viewerIsAuthor: viewerIsAuthor,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? TenturaTheme.light(),
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: BlocProvider.value(
          value: forwardCubit,
          child: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => unawaited(
                  showForwardCandidateContextSheet(
                    sourceContext: context,
                    forwardCubit: forwardCubit,
                    candidate: value,
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
  }

  testWidgets(
    'candidate sheet header shows identity and dismisses without selecting',
    (
      tester,
    ) async {
      final now = DateTime(2026, 6, 1, 12);
      final value = candidate(
        direct: true,
        joinedAt: now.subtract(const Duration(days: 20)),
      );
      await withClock(Clock.fixed(now), () async {
        await pumpHost(tester, value);
        await tester.pumpAndSettle();
        expect(find.textContaining('Joined 20 days'), findsOneWidget);

        final header = find.byType(TenturaSheetHeader);
        expect(header, findsOneWidget);
        final widget = tester.widget<TenturaSheetHeader>(header);
        expect(widget.title, value.profile.shownName);
        expect(
          widget.leading,
          isA<TenturaAvatar>().having(
            (avatar) => avatar.profile.id,
            'profile id',
            value.id,
          ),
        );
        expect(widget.subtitle, startsWith('Joined 20 days'));
        expect(
          find.descendant(of: header, matching: find.text(widget.subtitle!)),
          findsOneWidget,
        );
        final close = find.byType(TenturaDismissButton);
        expect(close, findsOneWidget);
        expect(find.descendant(of: header, matching: close), findsOneWidget);

        // The shared control currently renders its own IconButton(Icons.close).
        // A separate legacy IconButton, including one next to the header, fails.
        final closeIcons = find.widgetWithIcon(IconButton, Icons.close);
        final sharedCloseIcons = find.descendant(
          of: close,
          matching: closeIcons,
        );
        expect(
          closeIcons.evaluate().toSet().difference(
            sharedCloseIcons.evaluate().toSet(),
          ),
          isEmpty,
          reason: 'Close must not be duplicated by a legacy IconButton',
        );
        final selectedBefore = forwardCubit.state.selectedIds;
        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(header, findsNothing);
        expect(find.text(value.profile.shownName), findsNothing);
        expect(forwardCubit.state.selectedIds, selectedBefore);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets('candidate context shows an avatar without rating marks', (
    tester,
  ) async {
    await pumpHost(
      tester,
      const ForwardCandidate(profile: mutuallyTrustedRatedProfile),
    );
    await tester.pumpAndSettle();
    expect(find.text(mutuallyTrustedRatedProfile.displayName), findsOneWidget);
    final avatar = avatarFor(mutuallyTrustedRatedProfile.id);
    expect(avatar, findsOneWidget);
    expect(avatarRatingPaints(tester, avatar), isEmpty);
  });

  testWidgets('the routing reason explains mutual trust in words', (
    tester,
  ) async {
    await pumpHost(
      tester,
      const ForwardCandidate(
        profile: mutuallyTrustedRatedProfile,
        lineageGroup: LineageSuggestionGroup.involved,
        lineageReasonCode: 'lineageReasonHelpedBefore',
      ),
      size: kPhoneSurface,
      locale: const Locale('ru'),
    );
    await tester.pumpAndSettle();

    final heading = find.text('Откуда вы знакомы');
    final relevance = find.text('Почему для этого запроса');
    expect(heading, findsOneWidget);
    expect(relevance, findsOneWidget);
    expect(
      avatarRatingPaints(tester, avatarFor(mutuallyTrustedRatedProfile.id)),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
    final reason = find.text('Взаимное доверие');
    expect(reason, findsOneWidget);
    expect(
      tester.getTopLeft(reason).dy,
      greaterThan(tester.getTopLeft(heading).dy),
    );
    expect(
      tester.getTopLeft(reason).dy,
      lessThan(tester.getTopLeft(relevance).dy),
    );
  });

  testWidgets('joined 20 days ago shows Joined relative copy', (tester) async {
    final now = DateTime(2026, 6, 1, 12);
    await withClock(Clock.fixed(now), () async {
      await pumpHost(
        tester,
        candidate(
          direct: true,
          joinedAt: now.subtract(const Duration(days: 20)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Joined 20 days'), findsOneWidget);
    });
  });

  testWidgets('older join shows Member since month year', (tester) async {
    final now = DateTime(2026, 6, 1, 12);
    await withClock(Clock.fixed(now), () async {
      repository.responses.add(
        () async => CandidateConnectionContext(
          status: CandidateConnectionContextStatus.longPath,
          candidateJoinedAt: DateTime.utc(2025, 3, 4),
        ),
      );
      await pumpHost(
        tester,
        candidate(reach: const ForwardReach(kind: ForwardReachKind.wider)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Member since Mar 2025'), findsOneWidget);
    });
  });

  testWidgets('via_connection vouch copy appears before fetch completes', (
    tester,
  ) async {
    final pending = Completer<CandidateConnectionContext>();
    repository.responses.add(() => pending.future);
    await pumpHost(
      tester,
      candidate(
        reach: ForwardReach(
          kind: ForwardReachKind.viaConnection,
          via: [const Profile(id: 'V1', displayName: 'A')],
          viaCount: 1,
        ),
      ),
    );
    expect(find.text('Vouched for by A'), findsOneWidget);
    pending.complete(
      const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.unavailable,
      ),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('shared_request shows both-in title line', (tester) async {
    repository.responses.add(
      () async => const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.unavailable,
      ),
    );
    await pumpHost(
      tester,
      candidate(
        reach: const ForwardReach(
          kind: ForwardReachKind.sharedRequest,
          sharedRequest: (id: 'R1', title: 'Moving boxes'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Both in "Moving boxes"'), findsOneWidget);
  });

  testWidgets('wider five-node path collapses to four slots then expands', (
    tester,
  ) async {
    repository.responses.add(
      () async => const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.path,
        nodes: [
          CandidateConnectionNode(
            kind: CandidateConnectionNodeKind.viewer,
            id: 'U1',
            displayName: 'You',
          ),
          CandidateConnectionNode(
            kind: CandidateConnectionNodeKind.person,
            id: 'U3',
            displayName: 'B',
          ),
          CandidateConnectionNode(
            kind: CandidateConnectionNodeKind.person,
            id: 'U4',
            displayName: 'C',
          ),
          CandidateConnectionNode(
            kind: CandidateConnectionNodeKind.person,
            id: 'U5',
            displayName: 'D',
          ),
          CandidateConnectionNode(
            kind: CandidateConnectionNodeKind.candidate,
            id: 'U2',
            displayName: 'Alice',
          ),
        ],
      ),
    );
    await pumpHost(
      tester,
      candidate(reach: const ForwardReach(kind: ForwardReachKind.wider)),
    );
    await tester.pumpAndSettle();

    expect(find.text('…'), findsOneWidget);
    expect(find.byType(TenturaAvatar), findsNWidgets(4));
    await tester.tap(find.text('Show full path'));
    await tester.pumpAndSettle();
    expect(find.byType(TenturaAvatar), findsAtLeastNWidgets(6));
  });

  testWidgets('legacy path copy strings never render', (tester) async {
    repository.responses.add(
      () async => const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.path,
        nodes: [
          CandidateConnectionNode(kind: CandidateConnectionNodeKind.viewer),
          CandidateConnectionNode(
            kind: CandidateConnectionNodeKind.candidate,
            id: 'U2',
          ),
        ],
      ),
    );
    await pumpHost(
      tester,
      candidate(reach: const ForwardReach(kind: ForwardReachKind.wider)),
    );
    await tester.pumpAndSettle();
    expect(find.text('One path through your network.'), findsNothing);
    expect(find.textContaining('network snapshot'), findsNothing);
  });

  testWidgets('section order: how, why, about, then actions', (tester) async {
    repository.responses.add(
      () async => const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.unavailable,
      ),
    );
    await pumpHost(
      tester,
      candidate(reach: const ForwardReach(kind: ForwardReachKind.wider)),
    );
    await tester.pumpAndSettle();

    double top(Finder f) => tester.getTopLeft(f).dy;
    expect(
      top(find.text('How you know them')),
      lessThan(top(find.text('Why for this request'))),
    );
    expect(
      top(find.text('Why for this request')),
      lessThan(top(find.text('About'))),
    );
    expect(
      top(find.text('About')),
      lessThan(top(find.widgetWithText(FilledButton, 'Select'))),
    );
  });

  testWidgets('375x667 RU sheet headings', (tester) async {
    await usePhoneSurface(tester);
    repository.responses.add(
      () async => const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.unavailable,
      ),
    );
    await pumpHost(
      tester,
      const ForwardCandidate(
        profile: Profile(id: 'U2', displayName: 'Alice', myVote: 1, score: 50),
      ),
      locale: const Locale('ru'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Откуда вы знакомы'), findsOneWidget);
    expect(find.text('Почему для этого запроса'), findsNothing);
  });

  testWidgets('direct contact shows trust without repository call', (
    tester,
  ) async {
    await pumpHost(tester, candidate(direct: true));
    await tester.pumpAndSettle();

    expect(find.text('You trust them'), findsOneWidget);
    expect(repository.calls, 0);
  });

  testWidgets('loading does not block selection', (tester) async {
    final pending = Completer<CandidateConnectionContext>();
    repository.responses.add(() => pending.future);
    await pumpHost(
      tester,
      candidate(reach: const ForwardReach(kind: ForwardReachKind.wider)),
    );

    final select = find.widgetWithText(FilledButton, 'Select');
    expect(tester.widget<FilledButton>(select).onPressed, isNotNull);
    await tester.ensureVisible(select);
    await tester.tap(select);
    await tester.pump();
    expect(forwardCubit.state.selectedIds, {'U2'});

    pending.complete(
      const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.longPath,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Distant connection'), findsOneWidget);
  });

  testWidgets('transport failure retries once', (tester) async {
    repository.responses
      ..add(() => Future.error(StateError('offline')))
      ..add(
        () async => const CandidateConnectionContext(
          status: CandidateConnectionContextStatus.longPath,
        ),
      );
    await pumpHost(
      tester,
      candidate(
        description: '',
        reach: const ForwardReach(kind: ForwardReachKind.wider),
      ),
      theme: TenturaTheme.dark(),
      size: const Size(900, 900),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(repository.calls, 2);
    expect(find.text('Distant connection'), findsOneWidget);
  });

  testWidgets('candidate disappearance closes with generic unavailable copy', (
    tester,
  ) async {
    repository.responses.add(
      () async => const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.longPath,
      ),
    );
    await pumpHost(tester, candidate());
    await tester.pumpAndSettle();

    (forwardCubit as _MutableForwardCubit).removeCandidate();
    await tester.pumpAndSettle();

    expect(
      find.text('This person is no longer available.', findRichText: true),
      findsOneWidget,
    );
  });

  group('#730 the author and someone who dismissed the Request', () {
    const hint = 'They dismissed it — use People › Invite';
    const declined = ForwardCandidate(
      profile: Profile(id: 'U2', displayName: 'Carol', score: 1, rScore: 1),
      involvement: CandidateInvolvement.declined,
    );

    void longPath() => repository.responses.add(
      () async => const CandidateConnectionContext(
        status: CandidateConnectionContextStatus.longPath,
      ),
    );

    testWidgets('the sheet shows the People › Invite hint', (tester) async {
      longPath();
      await pumpHost(tester, declined, viewerIsAuthor: true);
      await tester.pumpAndSettle();
      expect(find.text(hint), findsOneWidget);
    });

    testWidgets('there is no dead Select button', (tester) async {
      longPath();
      await pumpHost(tester, declined, viewerIsAuthor: true);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilledButton, 'Select'), findsNothing);
      expect(
        find.widgetWithText(OutlinedButton, 'View full profile'),
        findsOne,
      );
    });
  });

  group('someone the viewer already forwarded to, 375x667 RU', () {
    const sent = ForwardCandidate(
      profile: Profile(id: 'U2', displayName: 'Carol', score: 1, rScore: 1),
      involvement: CandidateInvolvement.forwardedByMe,
      forwardEdgeId: 'edge-1',
      myForwardNote: 'Поможешь привезти сцену?',
    );

    Future<void> open(WidgetTester tester, ForwardCandidate value) async {
      repository.responses.add(
        () async => const CandidateConnectionContext(
          status: CandidateConnectionContextStatus.unavailable,
        ),
      );
      await pumpHost(
        tester,
        value,
        size: kPhoneSurface,
        locale: const Locale('ru'),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the status, the note and Cancel', (tester) async {
      await open(tester, sent);

      expect(find.text('В цепочке · от вас, не прочитано'), findsOneWidget);
      expect(find.text('Поможешь привезти сцену?'), findsOneWidget);
      expect(find.text('Отменить пересылку'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Выбрать'), findsNothing);
      expect(
        find.text('Откуда вы знакомы'),
        findsNothing,
        reason: 'nothing is known about the connection: no empty block',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Cancel is gone once they read it', (tester) async {
      await open(
        tester,
        sent.copyWith(recipientReadAt: DateTime.utc(2026, 12)),
      );

      expect(find.text('В цепочке · от вас, прочитано'), findsOneWidget);
      expect(find.text('Отменить пересылку'), findsNothing);
    });
  });
}
