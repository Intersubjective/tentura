import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_label.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_preview_sheet.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../ui/effect/fake_ui_effect_port.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/people_tags_widget_harness.dart';

class _StubContextCubit extends Cubit<GraphPersonContextState>
    implements GraphPersonContextCubit {
  @override
  Stream<LazyWriteNotice> get lazyWriteNotices => const Stream.empty();

  @override
  Future<void> retryTrust([GraphTrustRevert? revert]) async {}

  _StubContextCubit() : super(const GraphPersonContextState());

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

const _ego = Profile(id: 'ego', displayName: 'Ego');

final class _StubRepository implements ConstellationRepositoryPort {
  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => ConstellationField(
    loadedAt: DateTime.utc(2026, 9, 13),
    context: '',
  );
}

Future<ConstellationCubit> _previewCubit() async {
  final cubit = ConstellationCubit(
    case_: ConstellationStoreFixture(
      _StubRepository(),
      accountId: 'ego',
    ).store,
    viewer: _ego,
    loadOnCreate: false,
  );
  await cubit.load();
  return cubit;
}

const _forbiddenFragments = <String>[
  'from ',
  'via ',
  ' shared',
  ' has not seen',
  'recommended',
  'top',
  'trending',
];

ConstellationRequest _request({
  required String id,
  int status = 0,
  ConstellationHeldState held = ConstellationHeldState.none,
  String title = 'Borrow a drill',
  DateTime? startAt,
  List<String> needs = const [],
}) {
  return ConstellationRequest(
    id: id,
    authorId: 'author',
    title: title,
    needs: needs,
    primaryNeedSlug: needs.firstOrNull,
    status: status,
    startAt: startAt,
    isMine: held == ConstellationHeldState.mine,
    viewerHasActiveHelpOffer: held == ConstellationHeldState.offered,
    viewerIsRoomParticipant: held == ConstellationHeldState.participant,
    viewerHasForwardEdge: held == ConstellationHeldState.forwarded,
  );
}

Future<void> _pumpPreview(
  WidgetTester tester, {
  required ConstellationRequest request,
  String connectionThroughName = 'Bob',
}) async {
  final cubit = await _previewCubit();
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: const Locale('en'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: BlocProvider<ConstellationCubit>.value(
          value: cubit,
          child: Scaffold(
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 320,
                  maxHeight: 600,
                ),
                child: ConstellationRequestPreviewSheet(
                  request: request,
                  authorDisplayName: 'Ann',
                  connectionThroughName: connectionThroughName,
                  onOpen: () {},
                  onPrimaryAction: () {},
                  onForward: () {},
                  onClose: () {},
                  now: DateTime.utc(2026, 9, 13, 12),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _allRenderedStrings(WidgetTester tester) {
  final values = <String>[];
  for (final element in find.byType(Text).evaluate()) {
    final data = element.widget as Text;
    final text = data.data;
    if (text != null && text.isNotEmpty) {
      values.add(text);
    }
  }
  return values;
}

void _assertNoForbiddenCopy(Iterable<String> strings) {
  final l10n = lookupL10n(const Locale('en'));
  for (final value in strings) {
    if (value == l10n.constellationHideFromField ||
        value == l10n.constellationPinTarget ||
        value == l10n.constellationUnpinTarget) {
      continue;
    }
    final lower = value.toLowerCase();
    for (final fragment in _forbiddenFragments) {
      expect(
        lower.contains(fragment),
        isFalse,
        reason: 'Forbidden fragment "$fragment" in "$value"',
      );
    }
  }
}

void main() {
  final l10n = lookupL10n(const Locale('en'));

  group('constellationPreviewPrimaryActionLabel', () {
    const statuses = <int, String>{
      0: 'open',
      7: 'needsMoreHelp',
      8: 'enoughHelp',
    };

    const heldStates = <ConstellationHeldState, String>{
      ConstellationHeldState.none: 'none',
      ConstellationHeldState.offered: 'offered',
      ConstellationHeldState.participant: 'participant',
      ConstellationHeldState.mine: 'mine',
    };

    for (final statusEntry in statuses.entries) {
      for (final heldEntry in heldStates.entries) {
        test(
          '${statusEntry.value} × ${heldEntry.value} primary action',
          () {
            final request = _request(
              id: 'r',
              status: statusEntry.key,
              held: heldEntry.key,
            );
            final label = constellationPreviewPrimaryActionLabel(l10n, request);

            final expected = switch (heldEntry.key) {
              ConstellationHeldState.mine => l10n.openBeacon,
              ConstellationHeldState.offered => l10n.beaconCtaEditHelpOffer,
              ConstellationHeldState.participant => l10n.openBeacon,
              ConstellationHeldState.none =>
                statusEntry.key == 8
                    ? l10n.beaconOfferHelpAsBackup
                    : l10n.labelOfferHelp,
              ConstellationHeldState.forwarded => l10n.openBeacon,
            };

            expect(label, expected);
          },
        );
      }
    }
  });

  test('Edit help offer from constellation opens People tab', () {
    expect(
      constellationHeldOpenViewTab(ConstellationHeldState.offered),
      kBeaconViewTabPeople,
    );
    expect(constellationHeldOpenViewTab(ConstellationHeldState.none), isNull);
    expect(constellationHeldOpenViewTab(ConstellationHeldState.mine), isNull);
  });

  group('CTA dedup', () {
    testWidgets(
      'hides outlined Open when primary label is also Open',
      (tester) async {
        await _pumpPreview(
          tester,
          request: _request(
            id: 'fwd',
            held: ConstellationHeldState.forwarded,
          ),
        );

        expect(find.text(l10n.openBeacon), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, l10n.openBeacon),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(OutlinedButton, l10n.openBeacon),
          findsNothing,
        );
      },
    );

    testWidgets(
      'keeps outlined Open when primary is a different action',
      (tester) async {
        await _pumpPreview(
          tester,
          request: _request(
            id: 'new',
            held: ConstellationHeldState.none,
          ),
        );

        expect(
          find.widgetWithText(OutlinedButton, l10n.openBeacon),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(FilledButton, l10n.labelOfferHelp),
          findsOneWidget,
        );
      },
    );
  });

  // #458: Pin was a full-width filled button, the same weight as the
  // primary action; it is a secondary (outlined or text) button whose
  // tooltip explains anchoring.
  group('Pin weight', () {
    Finder pinButton() =>
        find.byKey(TestIds.key(TestIds.constellationPinTarget));

    Iterable<Widget> filledInPreview(WidgetTester tester) => find
        .descendant(
          of: find.byType(ConstellationRequestPreviewSheet),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        )
        .evaluate()
        .map((e) => e.widget);

    testWidgets('Pin is a secondary button, not a filled one', (
      tester,
    ) async {
      await _pumpPreview(tester, request: _request(id: 'new'));

      expect(pinButton(), findsOneWidget);
      final pin = tester.widget(pinButton());
      expect(
        pin,
        isNot(isA<FilledButton>()),
        reason: 'Pin must not carry primary (filled) weight',
      );
      expect(
        pin is OutlinedButton || pin is TextButton,
        isTrue,
        reason: 'Pin is an outlined or text button, got ${pin.runtimeType}',
      );
      // Guard: the primary action keeps its filled weight and is the only
      // filled button on the sheet.
      final filled = filledInPreview(tester).toList();
      expect(filled, hasLength(1));
      expect(
        find.descendant(
          of: find.byWidget(filled.single),
          matching: find.text(l10n.labelOfferHelp),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Pin has a tooltip explaining anchoring', (tester) async {
      await _pumpPreview(tester, request: _request(id: 'new'));

      final tooltip = find.ancestor(
        of: pinButton(),
        matching: find.byType(Tooltip),
      );
      expect(tooltip, findsWidgets);
      final message = tester.widget<Tooltip>(tooltip.first).message;
      expect(message, isNotNull);
      expect(message!.trim(), isNotEmpty);
      expect(
        message,
        isNot(l10n.constellationPinTarget),
        reason: 'the tooltip explains what pinning does, not just "Pin"',
      );
    });
  });

  // #355: the header showed the capability and "Help needed" only the status.
  testWidgets('header is the title; Help needed lists the needs', (
    tester,
  ) async {
    await _pumpPreview(
      tester,
      request: _request(
        id: 'couch',
        title: 'Move a couch',
        needs: const ['transport', 'physical_help'],
      ),
    );

    expect(find.text('Move a couch'), findsOneWidget);
    expect(
      find.textContaining(
        '${l10n.capabilityTagTransport}, ${l10n.capabilityTagPhysicalHelp}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Field preview uses the Open lifecycle label', (tester) async {
    await _pumpPreview(tester, request: _request(id: 'open'));
    expect(find.text(l10n.constellationRequestStatusOpen), findsOneWidget);
  });

  group('forbidden copy', () {
    testWidgets('preview sheet renders no forbidden strings', (tester) async {
      await _pumpPreview(
        tester,
        request: _request(
          id: 'r1',
          status: 8,
          startAt: DateTime.utc(2026, 9, 13, 18),
        ),
        connectionThroughName: 'Bob',
      );

      _assertNoForbiddenCopy(_allRenderedStrings(tester));
      expect(
        find.text(l10n.constellationConnectionLabel('Bob')),
        findsOneWidget,
      );
      expect(find.text(l10n.constellationNotReferral), findsOneWidget);
    });

    testWidgets('label widget renders no forbidden strings', (tester) async {
      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: ConstellationRequestLabel(
                request: _request(
                  id: 'r1',
                  status: 8,
                  held: ConstellationHeldState.offered,
                  startAt: DateTime.utc(2026, 9, 13, 18),
                ),
                now: DateTime.utc(2026, 9, 13, 12),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      _assertNoForbiddenCopy(_allRenderedStrings(tester));
    });
  });

  group('held request annotation', () {
    testWidgets('held request label shows annotation and stays visible', (
      tester,
    ) async {
      final request = _request(
        id: 'held',
        held: ConstellationHeldState.offered,
        status: 0,
      );

      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: ConstellationRequestLabel(request: request),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Borrow a drill'), findsOneWidget);
      expect(find.text(l10n.constellationHeldOffered), findsOneWidget);
    });

    testWidgets('person panel lists held request annotated, not hidden', (
      tester,
    ) async {
      final request = _request(
        id: 'held',
        held: ConstellationHeldState.participant,
      );
      var expanded = false;

      await tester.pumpPeopleTagsWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<GraphPersonContextCubit>(
                  create: (_) => _StubContextCubit(),
                ),
                BlocProvider<ScreenCubit>(
                  create: (_) => ScreenCubit(FakeUiEffectPort()),
                ),
              ],
              child: StatefulBuilder(
                builder: (context, setState) => Scaffold(
                  body: GraphPersonContextPanel(
                    profile: const Profile(id: 'peer', displayName: 'Peer'),
                    focusedNode: const UserNode(
                      user: Profile(id: 'peer', displayName: 'Peer'),
                    ),
                    discoverableRequests: [request],
                    requestsExpanded: expanded,
                    onToggleRequestsExpanded: () {
                      setState(() => expanded = !expanded);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.text(l10n.constellationPersonShowRequests(1)),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('constellation.person_expand')));
      await tester.pump();

      expect(find.textContaining('Borrow a drill'), findsOneWidget);
      expect(find.text(l10n.constellationHeldParticipant), findsOneWidget);
    });
  });

  group('connection path', () {
    test('first-hop peer id skips direct authors', () {
      expect(
        constellationConnectionThroughPeerId(
          egoId: 'ego',
          authorId: 'ann',
          parent: const {'ann': 'ego'},
        ),
        isNull,
      );
      expect(
        constellationConnectionThroughPeerId(
          egoId: 'ego',
          authorId: 'carol',
          parent: const {'carol': 'bob', 'bob': 'ego'},
        ),
        'bob',
      );
    });
  });
}
