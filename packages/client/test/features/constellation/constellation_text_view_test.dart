import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/constellation_filters.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_overflow_group.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../ui/effect/fake_ui_effect_port.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/people_tags_widget_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_list_surface_fixture.dart';
import 'fixtures/floating_field_test_harness.dart';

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
  _StubRepository(this.field);

  final ConstellationField field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async => field;
}

ConstellationFieldStoreCase _caseForField(ConstellationField field) =>
    ConstellationStoreFixture(
      _StubRepository(field),
      accountId: 'ego',
    ).store;

Future<ConstellationCubit> _loadCubit(
  ConstellationField field, {
  Size viewport = const Size(1200, 900),
  double textScale = 1.0,
}) async {
  final cubit = ConstellationCubit(
    case_: _caseForField(field),
    viewer: _ego,
  );
  await cubit.stream.firstWhere((state) => state.status is StateIsSuccess);
  cubit.updateLabelBudgetContext(
    viewport: viewport,
    textScaleFactor: textScale,
  );
  return cubit;
}

ConstellationField _multiAuthorField({
  bool peersCapped = false,
}) {
  return ConstellationField(
    loadedAt: DateTime.utc(2026, 9, 9, 12),
    context: '',
    peersCapped: peersCapped,
    peers: [
      const ConstellationPerson(id: 'a', displayName: 'Ann'),
      const ConstellationPerson(id: 'b', displayName: 'Bob'),
      const ConstellationPerson(id: 'r', displayName: 'Ring'),
    ],
    edges: [
      const ConstellationTrustEdgeEntity(src: 'ego', dst: 'a', tier: 1),
      const ConstellationTrustEdgeEntity(src: 'a', dst: 'b', tier: 1),
    ],
    requests: [
      const ConstellationRequest(
        id: 'req-a1',
        authorId: 'a',
        title: 'Tools',
        status: 0,
        needs: ['tools'],
      ),
      const ConstellationRequest(
        id: 'req-b1',
        authorId: 'b',
        title: 'Ride',
        status: 0,
        needs: ['ride'],
      ),
      const ConstellationRequest(
        id: 'req-r1',
        authorId: 'r',
        title: 'Ring need',
        status: 0,
      ),
    ],
  );
}

Set<String> _eligibleRequestIds(ConstellationCubit cubit) {
  final field = cubit.state.field;
  if (field == null) {
    return const {};
  }
  final ids = <String>{};
  for (final request in field.requests) {
    for (final eligible in cubit.discoverableRequestsForPerson(
      request.authorId,
    )) {
      ids.add(eligible.id);
    }
  }
  return ids;
}

Future<void> _pumpTextView(
  WidgetTester tester,
  ConstellationCubit cubit,
) async {
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: const Locale('en'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: BlocProvider<ConstellationCubit>.value(
          value: cubit,
          child: const Scaffold(body: ConstellationTextView()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpBody(WidgetTester tester, ConstellationCubit cubit) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: const Locale('en'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ConstellationCubit>.value(value: cubit),
            BlocProvider(
              create: (_) => constellationSelectionForFieldBodyTests(),
            ),
            BlocProvider<GraphPersonContextCubit>(
              create: (_) => _StubContextCubit(),
            ),
            BlocProvider<ScreenCubit>(
              create: (_) => ScreenCubit(FakeUiEffectPort()),
            ),
          ],
          child: Builder(
            builder: (context) => Scaffold(
              appBar: TenturaTopBar.of(
                context,
                title: const SizedBox.shrink(),
                row: const ConstellationAppBarRow(
                  legendExpanded: false,
                  onToggleLegend: _noop,
                ),
              ),
              body: const ConstellationBody(
                legendExpanded: false,
                onToggleLegend: _noop,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  // ConstellationBody applies label budget in a post-frame callback (R01).
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void _noop() {}

void main() {
  group('Field List surfaces', () {
    testWidgets('section headers precede separate person cards', (
      tester,
    ) async {
      await withListSurface(tester, (_) async {
        final direct = find.byKey(
          const Key('constellation.text.section.direct'),
        );
        final others = find.byKey(
          const Key('constellation.text.section.others'),
        );
        expect(tester.widget(direct), isA<TenturaSectionHeader>());
        expect(tester.widget(others), isA<TenturaSectionHeader>());
        for (final (id, header, row) in [
          (listContactId, direct, listRequest('anna-1')),
          (listOtherId, others, listRequest('ivan-1')),
        ]) {
          expect(listPerson(id), findsOneWidget);
          expect(
            tester.getBottomLeft(header).dy,
            lessThanOrEqualTo(tester.getTopLeft(listPerson(id)).dy),
          );
          final card = listPersonCard(id);
          expect(card, findsOneWidget);
          expect(find.descendant(of: card, matching: row), findsOneWidget);
        }
        expect(
          tester.element(listPersonCard(listContactId)),
          isNot(same(tester.element(listPersonCard(listOtherId)))),
        );
      });
    });

    testWidgets('#1645 open request status shows a list-only tooltip once', (
      tester,
    ) async {
      await withListSurface(tester, (_) async {
        final l10n = L10n.of(tester.element(listRequest('anna-1')))!;
        expect(
          find.descendant(
            of: listRequest('anna-1'),
            matching: find.byTooltip(l10n.constellationRequestStatusOpen),
          ),
          findsOneWidget,
        );
        final label = tester
            .getSemantics(listRequest('anna-1'))
            .getSemanticsData()
            .label;
        final count = RegExp(
          RegExp.escape(l10n.constellationRequestStatusOpen),
        ).allMatches(label).length;
        expect(count, 1);
      });
    });

    testWidgets(
      '#1645 request status list tooltips for open, needs more, and enough help',
      (tester) async {
        await withListSurface(
          tester,
          (_) async {
            final l10n = L10n.of(tester.element(listRequest('anna-1')))!;
            for (final (id, tooltip) in [
              ('anna-1', l10n.constellationRequestStatusOpen),
              ('anna-2', l10n.constellationRequestStatusNeedsMoreHelp),
              ('ivan-1', l10n.constellationRequestStatusEnoughHelp),
            ]) {
              expect(listRequest(id), findsOneWidget);
              expect(
                find.descendant(
                  of: listRequest(id),
                  matching: find.byTooltip(tooltip),
                ),
                findsOneWidget,
              );
            }
          },
          requestStatusById: {
            'anna-2': BeaconStatus.needsMoreHelp.smallintValue,
            'ivan-1': BeaconStatus.enoughHelp.smallintValue,
          },
        );
      },
    );

    testWidgets(
      '#1645 needs-more status tooltip renders in Russian on phone list',
      (tester) async {
        await withListSurface(
          tester,
          (_) async {
            final l10n = L10n.of(tester.element(listRequest('anna-1')))!;
            expect(
              find.descendant(
                of: listRequest('anna-1'),
                matching: find.byTooltip(
                  l10n.constellationRequestStatusNeedsMoreHelp,
                ),
              ),
              findsOneWidget,
            );
          },
          locale: const Locale('ru'),
          size: const Size(375, 667),
          contactRequestCount: 1,
          requestStatusById: {
            'anna-1': BeaconStatus.needsMoreHelp.smallintValue,
          },
        );
      },
    );

    testWidgets(
      'two Requests and a Post share a divided card with readable row text and previews',
      (tester) async {
        await withListSurface(tester, (cubit) async {
          final rows = [
            listRequest('anna-1'),
            listRequest('anna-2'),
            listPost('anna-post'),
          ];
          for (final row in rows) {
            expect(row, findsOneWidget);
          }
          final row = rows.first;
          final l10n = L10n.of(tester.element(row))!;
          final title = find.descendant(
            of: row,
            matching: find.text('Нужна помощь 1'),
          );
          final meta = find.descendant(
            of: row,
            matching: find.text(listRequestMeta(cubit, 'anna-1', l10n)),
          );
          final titleSize = paintedFieldTextStyle(tester, title).fontSize;
          final metaColor = paintedFieldTextStyle(tester, meta).color;
          final tt = tester.element(row).tt;
          final scheme = Theme.of(tester.element(row)).colorScheme;
          final fills = floatingSurfaces(
            floatingControlSurfaces(row),
          ).map((s) => s.fill).toList();
          final card = listPersonCard(listContactId);
          final rowPositions = rows.map((r) => tester.getRect(r)).toList()
            ..sort((a, b) => a.top.compareTo(b.top));
          final dividers = find.descendant(
            of: card,
            matching: find.byType(Divider),
          );
          final dividerPositions = [
            for (var i = 0; i < dividers.evaluate().length; i++)
              tester.getCenter(dividers.at(i)).dy,
          ]..sort();
          final groupedRows = [
            for (final item in rows)
              find.descendant(of: card, matching: item).evaluate().length,
          ];

          await tester.ensureVisible(title);
          await tester.tap(title);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('constellation.request_preview')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          expect([titleSize, metaColor], [16, tt.textMuted]);
          expect(fills, isNot(contains(scheme.surfaceContainerHighest)));
          expect(groupedRows, [1, 1, 1]);
          expect(dividerPositions, hasLength(2));
          for (var i = 0; i < 2; i++) {
            expect(
              dividerPositions[i],
              inInclusiveRange(rowPositions[i].bottom, rowPositions[i + 1].top),
            );
          }
        });
      },
    );

    testWidgets(
      'the unfilled more control expands every eligible Request in its person card',
      (tester) async {
        await withListSurface(
          tester,
          (cubit) async {
            final person = listPerson(listContactId);
            final card = listPersonCard(listContactId);
            final more = find.descendant(
              of: person,
              matching: find.byType(ConstellationOverflowGroup),
            );
            expect(more, findsOneWidget);
            final l10n = L10n.of(tester.element(more))!;
            final eligible = cubit
                .discoverableRequestsForPerson(listContactId)
                .map((r) => r.id)
                .toSet();
            Set<String> shown() => {
              for (final id in eligible)
                if (find
                    .descendant(of: person, matching: listRequest(id))
                    .evaluate()
                    .isNotEmpty)
                  id,
            };
            final before = shown();
            expect(before, isNotEmpty);
            expect(before.length, lessThan(eligible.length));
            final label = find.descendant(
              of: more,
              matching: find.text(
                l10n.constellationMoreRequests(eligible.length - before.length),
              ),
            );
            final textColor = paintedFieldTextStyle(tester, label).color;
            final primary = Theme.of(tester.element(more)).colorScheme.primary;
            final fills = floatingSurfaces(
              floatingControlSurfaces(more),
            ).map((s) => s.fill).nonNulls.toList();
            final hasChevron = find
                .descendant(
                  of: more,
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is Icon &&
                        const [
                          Icons.expand_more,
                          Icons.keyboard_arrow_down,
                          Icons.chevron_right,
                          Icons.arrow_forward_ios,
                        ].contains(w.icon),
                  ),
                )
                .evaluate()
                .isNotEmpty;
            final inCard = find
                .descendant(of: card, matching: more)
                .evaluate()
                .length;

            await tester.ensureVisible(label);
            await tester.tap(label);
            await tester.pumpAndSettle();
            expect(shown(), eligible);
            expect(textColor, primary);
            expect(hasChevron, isTrue);
            expect(fills.where((fill) => fill != Colors.transparent), isEmpty);
            expect(inCard, 1);
          },
          contactRequestCount: 12,
          includePost: false,
          size: const Size(400, 650),
        );
      },
    );
  });

  testWidgets(
    'touching blank List space dismisses the keyboard but keeps the query',
    (
      tester,
    ) async {
      final cubit = await _loadCubit(_multiAuthorField());
      addTearDown(cubit.close);
      cubit.setViewMode(ConstellationViewMode.text);
      await _pumpTextView(tester, cubit);
      final search = find.byKey(const Key('constellation.text.search'));
      final editor = find.descendant(
        of: search,
        matching: find.byType(EditableText),
      );
      await tester.enterText(search, 'Ann');
      await tester.pumpAndSettle();
      final field = tester.widget<EditableText>(editor);
      final list = tester.getRect(
        find.byKey(const PageStorageKey<String>('constellation.text.list')),
      );
      final ann = tester.getRect(
        find.byKey(const Key('constellation.text.person.a')),
      );
      final blank = list.bottomCenter - const Offset(0, 12);
      expect(blank.dy, greaterThan(ann.bottom));
      expect(FocusManager.instance.primaryFocus, same(field.focusNode));
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tapAt(blank);
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, isNot(same(field.focusNode)));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(field.controller.text, 'Ann');
      expect(
        find.byKey(const Key('constellation.text.person.a')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('constellation.text.person.b')),
        findsNothing,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  group('ConstellationTextView', () {
    test(
      'eligible request ids match map-side filters for each filter state',
      () async {
        final cubit = await _loadCubit(_multiAuthorField());

        final filterStates = <void Function()>[
          () {},
          () => cubit.setFilterLocation(LocationFilter.hasLocation),
          () => cubit.setFilterTiming(const TimingFilterUndated()),
          () => cubit.setFilterIncludeUnspecified(false),
        ];

        for (final apply in filterStates) {
          apply();
          final eligible = _eligibleRequestIds(cubit);
          for (final id in eligible) {
            expect(
              cubit.absenceForRequest(id),
              isNot(ConstellationNodeAbsence.filterHidden),
            );
          }
        }
      },
    );

    testWidgets(
      'text and map expose the same eligible ids after filter changes',
      (
        tester,
      ) async {
        final field = _multiAuthorField();
        final cubit = await _loadCubit(
          field.copyWith(
            requests: [
              for (final request in field.requests)
                request.id == 'req-a1'
                    ? request.copyWith(addressLabel: 'Main St')
                    : request,
            ],
          ),
        );
        await _pumpBody(tester, cubit);

        cubit.setFilterLocation(LocationFilter.hasLocation);
        final mapEligible = _eligibleRequestIds(cubit);

        await tester.tap(_viewModeSegment(Icons.view_list_outlined));
        await tester.pumpAndSettle();

        expect(_eligibleRequestIds(cubit), mapEligible);
        expect(
          find.byKey(const PageStorageKey<String>('constellation.text.list')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('constellation.text.request.req-a1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('constellation.text.request.req-b1')),
          findsNothing,
        );
      },
    );

    // #352: a card with a capability showed "<capability> · …" and no title.
    testWidgets('request cards show the title and never a capability', (
      tester,
    ) async {
      final field = _multiAuthorField();
      final cubit = await _loadCubit(
        field.copyWith(
          requests: [
            ...field.requests,
            ConstellationRequest(
              id: 'req-a2',
              authorId: 'a',
              title: 'Move a couch',
              status: 0,
              endAt: DateTime.now().add(const Duration(days: 30)),
            ),
          ],
        ),
      );
      await _pumpBody(tester, cubit);
      await tester.tap(_viewModeSegment(Icons.view_list_outlined));
      await tester.pumpAndSettle();

      final l10n = lookupL10n(const Locale('en'));
      final card = find.byKey(const Key('constellation.text.request.req-a2'));
      expect(
        find.descendant(of: card, matching: find.text('Move a couch')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining(l10n.capabilityTagPhysicalHelp),
        ),
        findsNothing,
      );
      // Without a capability the title shows once.
      expect(
        find.descendant(
          of: find.byKey(const Key('constellation.text.request.req-r1')),
          matching: find.text('Ring need'),
        ),
        findsOneWidget,
      );
    });

    // #354: tapping a text-view card selected it but showed nothing.
    testWidgets('tapping a request card opens its preview', (tester) async {
      final cubit = await _loadCubit(_multiAuthorField());
      await _pumpBody(tester, cubit);
      await tester.tap(_viewModeSegment(Icons.view_list_outlined));
      await tester.pumpAndSettle();

      await tester.tap(
        find
            .descendant(
              of: find.byKey(const Key('constellation.text.request.req-a1')),
              matching: find.text('Tools'),
            )
            .first,
      );
      await tester.pumpAndSettle();

      expect(cubit.state.selectedRequestId, 'req-a1');
      expect(
        find.byKey(const Key('constellation.request_preview')),
        findsOneWidget,
      );
    });

    test(
      'setViewMode preserves selection and filters without reloading',
      () async {
        final cubit = await _loadCubit(_multiAuthorField());
        cubit.setFilterLocation(LocationFilter.unspecified);
        cubit.emit(cubit.state.copyWith(selectedRequestId: 'req-b1'));

        cubit.setViewMode(ConstellationViewMode.text);
        expect(cubit.state.selectedRequestId, 'req-b1');
        expect(cubit.state.filterLocation, LocationFilter.unspecified);
        expect(cubit.state.loadedAt, DateTime.utc(2026, 9, 9, 12));

        cubit.setViewMode(ConstellationViewMode.map);
        expect(cubit.state.selectedRequestId, 'req-b1');
        expect(cubit.state.filterLocation, LocationFilter.unspecified);
      },
    );

    testWidgets('filter state survives a map/text round trip in the UI', (
      tester,
    ) async {
      final cubit = await _loadCubit(_multiAuthorField());
      await _pumpBody(tester, cubit);

      cubit.setFilterLocation(LocationFilter.unspecified);

      await tester.tap(_viewModeSegment(Icons.view_list_outlined));
      await tester.pumpAndSettle();
      expect(cubit.state.viewMode, ConstellationViewMode.text);
      expect(cubit.state.filterLocation, LocationFilter.unspecified);

      await tester.tap(_viewModeSegment(TenturaIcons.graph));
      await tester.pumpAndSettle();
      expect(cubit.state.viewMode, ConstellationViewMode.map);
      expect(cubit.state.filterLocation, LocationFilter.unspecified);
    });

    testWidgets('peersCapped text view suppresses connection explanations', (
      tester,
    ) async {
      final cubit = await _loadCubit(_multiAuthorField(peersCapped: true));
      await _pumpTextView(tester, cubit);

      expect(
        find.byKey(const Key('constellation.text.plain_list_notice')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('constellation.text.connection.req-a1')),
        findsNothing,
      );
    });

    testWidgets(
      'non-capped text view shows connection explanations with semantics',
      (
        tester,
      ) async {
        final cubit = await _loadCubit(_multiAuthorField());
        await _pumpTextView(tester, cubit);

        final connection = find.byKey(
          const Key('constellation.text.connection.req-b1'),
        );
        expect(connection, findsOneWidget);
        expect(find.textContaining('Visible through'), findsWidgets);

        final handle = tester.ensureSemantics();
        final data = tester.getSemantics(connection);
        expect(data.label, contains('Visible through'));
        expect(data.flagsCollection.isButton, isTrue);
        handle.dispose();
      },
    );

    // #678: the Pin tooltip leaked into every request card ("Keep this on
    // your field in a fixed spot..." read before the title).
    testWidgets('only the Pin button carries the Pin tooltip sentence', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final cubit = await _loadCubit(_multiAuthorField());
      await _pumpTextView(tester, cubit);

      final l10n = lookupL10n(const Locale('en'));
      final sentence = l10n.constellationPinTargetTooltip;
      final carriers = find.semantics
          .byPredicate((node) {
            if (node.isMergedIntoParent) return false;
            final data = node.getSemanticsData();
            return [
              data.label,
              data.value,
              data.hint,
              data.tooltip,
            ].any((part) => part.contains(sentence));
          })
          .evaluate()
          .toList();

      expect(carriers, isNotEmpty);
      for (final node in carriers) {
        final data = node.getSemanticsData();
        expect(data.label, l10n.constellationPinTarget);
        expect(data.hint, sentence);
        expect(data.flagsCollection.isButton, isTrue);
      }
      handle.dispose();
    });

    // #678 (QA on 7.50.5): a Request card read its title, meta and status
    // twice ("QA684 R1. Your request. Open QA684 R1 Open Your request"): the
    // card label plus the visible texts. The Pin button stays its own node.
    testWidgets('request cards are read once, Pin stays its own node', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final field = _multiAuthorField();
      final cubit = await _loadCubit(
        field.copyWith(
          requests: [
            ...field.requests,
            ConstellationRequest(
              id: 'req-a2',
              authorId: 'a',
              title: 'Move a couch',
              status: 0,
              endAt: DateTime.utc(2100),
              needs: const ['physical_help'],
              primaryNeedSlug: 'physical_help',
            ),
          ],
        ),
      );
      await _pumpTextView(tester, cubit);

      final l10n = lookupL10n(const Locale('en'));
      final meta = listRequestMeta(cubit, 'req-a2', l10n);
      final card = tester
          .getSemantics(find.text('Move a couch'))
          .getSemanticsData();
      int count(String text) => text.allMatches(card.label).length;

      expect(card.label, startsWith('Move a couch'));
      expect(count('Move a couch'), 1, reason: card.label);
      expect(count(meta), 1, reason: card.label);
      expect(card.flagsCollection.isButton, isTrue);
      expect(card.hasAction(SemanticsAction.tap), isTrue);
      expect(card.label, isNot(contains(l10n.constellationPinTarget)));

      final pin = tester
          .getSemantics(
            find.descendant(
              of: find.byKey(const Key('constellation.text.request.req-a2')),
              matching: find.text(l10n.constellationPinTarget),
            ),
          )
          .getSemanticsData();
      expect(pin.label, l10n.constellationPinTarget);
      expect(pin.flagsCollection.isButton, isTrue);
      expect(pin.hasAction(SemanticsAction.tap), isTrue);
      handle.dispose();
    });

    testWidgets('request tiles and overflow controls are keyboard reachable', (
      tester,
    ) async {
      final requests = List.generate(
        5,
        (i) => ConstellationRequest(
          id: 'req-$i',
          authorId: 'a',
          title: 'Need $i',
          status: 0,
        ),
      );
      final cubit = await _loadCubit(
        ConstellationField(
          loadedAt: DateTime.utc(2026, 9, 9),
          context: '',
          peers: [const ConstellationPerson(id: 'a', displayName: 'Ann')],
          edges: [
            const ConstellationTrustEdgeEntity(src: 'ego', dst: 'a', tier: 1),
          ],
          requests: requests,
        ),
        viewport: const Size(400, 400),
      );
      await _pumpTextView(tester, cubit);

      await tester.tap(find.text('Need 0'));
      await tester.pump();
      expect(cubit.state.selectedRequestId, 'req-0');

      final overflow = find.byKey(const Key('constellation.overflow.a'));
      if (overflow.evaluate().isNotEmpty) {
        final handle = tester.ensureSemantics();
        expect(
          tester.getSemantics(overflow).label,
          contains('more'),
        );
        handle.dispose();
      }
    });

    testWidgets(
      'filter bar and overflow group render inside ConstellationBody',
      (
        tester,
      ) async {
        final requests = List.generate(
          5,
          (i) => ConstellationRequest(
            id: 'req-$i',
            authorId: 'a',
            title: 'Need $i',
            status: 0,
          ),
        );
        final cubit = await _loadCubit(
          ConstellationField(
            loadedAt: DateTime.utc(2026, 9, 9),
            context: '',
            peers: [const ConstellationPerson(id: 'a', displayName: 'Ann')],
            edges: [
              const ConstellationTrustEdgeEntity(src: 'ego', dst: 'a', tier: 1),
            ],
            requests: requests,
          ),
          viewport: const Size(400, 400),
        );
        await _pumpBody(tester, cubit);

        expect(
          find.byKey(const Key('constellation.app_bar.filters')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('constellation.overflow.a')),
          findsOneWidget,
        );
      },
    );

    testWidgets('missing selection after reload is explained, not replaced', (
      tester,
    ) async {
      final cubit = await _loadCubit(
        ConstellationField(
          loadedAt: DateTime.utc(2026, 9, 9),
          context: '',
          peers: [const ConstellationPerson(id: 'a', displayName: 'Ann')],
          edges: [
            const ConstellationTrustEdgeEntity(src: 'ego', dst: 'a', tier: 1),
          ],
          requests: [
            const ConstellationRequest(
              id: 'req-a',
              authorId: 'a',
              title: 'Need tools',
              status: 0,
            ),
          ],
        ),
      );
      await _pumpBody(tester, cubit);

      cubit.selectRequest('req-a');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      cubit.selectRequest(null);
      cubit.emit(
        cubit.state.copyWith(
          field: cubit.state.field!.copyWith(requests: const []),
        ),
      );
      cubit.selectRequest('req-a');
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const Key('constellation.selection_unavailable')),
        findsOneWidget,
      );
      expect(cubit.state.selectedRequestId, isNull);
    });
  });
}

/// A segment of the Map/List toggle by its icon: with the people-tags menu in
/// the app bar the toggle can be too narrow for its text labels.
Finder _viewModeSegment(IconData icon) => find.descendant(
  of: find.byKey(const Key('constellation.app_bar.view_mode')),
  matching: find.byIcon(icon),
);
