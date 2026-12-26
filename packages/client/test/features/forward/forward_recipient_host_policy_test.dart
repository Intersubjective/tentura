import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';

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
  DateTime? todayUtc,
}) => forwardRecipientCaption(
  candidate: candidate,
  host: host,
  todayUtc: todayUtc ?? _todayUtc,
  l10n: lookupL10n(const Locale('en')),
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
