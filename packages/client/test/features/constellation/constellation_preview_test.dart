import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_post_preview_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_label.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_preview_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_status_marker.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/domain/entity/lazy_write_notice.dart';
import 'package:tentura/features/graph/domain/use_case/graph_trust_write_case.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../ui/effect/fake_ui_effect_port.dart';

import '../../support/constellation_store_fixture.dart';
import '../../support/field_sheet_checks.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/request_schedule_cases.dart';
import 'fixtures/constellation_reference_fixture.dart';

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
  _StubRepository([this.field]);
  final ConstellationField? field;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async =>
      field ??
      ConstellationField(
        loadedAt: DateTime.utc(2026, 9, 13),
        context: '',
      );
}

Future<ConstellationCubit> _previewCubit([ConstellationField? field]) async {
  final cubit = ConstellationCubit(
    case_: ConstellationStoreFixture(
      _StubRepository(field),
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
}) => _pumpPreviewSheet(
  tester,
  ConstellationRequestPreviewSheet(
    request: request,
    authorDisplayName: 'Ann',
    connectionThroughName: connectionThroughName,
    onOpen: () {},
    onPrimaryAction: () {},
    onForward: () {},
    onClose: () {},
    now: DateTime.utc(2026, 9, 13, 12),
  ),
);

Future<void> _pumpPreviewSheet(
  WidgetTester tester,
  Widget sheet, {
  Locale locale = const Locale('en'),
  double? innerHeight,
  ConstellationField? field,
}) async {
  final cubit = await _previewCubit(field);
  addTearDown(cubit.close);
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: BlocProvider<ConstellationCubit>.value(
          value: cubit,
          child: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 320,
                    maxHeight: innerHeight == null
                        ? 600
                        : innerHeight + context.tt.cardPadding.vertical,
                  ),
                  child: sheet,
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

Finder _previewHeader(Finder sheet, String title) {
  final header = find.descendant(
    of: sheet,
    matching: find.byType(TenturaSheetHeader),
  );
  expect(header, findsOneWidget);
  expect(
    find.descendant(of: header, matching: find.text(title)),
    findsOneWidget,
  );
  return header;
}

Finder _previewClose(WidgetTester tester, Finder header) {
  final close = find.descendant(
    of: header,
    matching: find.byType(TenturaDismissButton),
  );
  expect(close, findsOneWidget);
  final size = tester.getSize(close);
  expect(size.width, greaterThanOrEqualTo(48));
  expect(size.height, greaterThanOrEqualTo(48));
  return close;
}

void _expectPreviewGeometry(WidgetTester tester, Finder sheet, Finder action) {
  // Measured before the header migration at 375×667, Russian, in the
  // centred 320×600 preview constraint supplied by this harness.
  expect(tester.getRect(sheet), const Rect.fromLTRB(27.5, 33.5, 347.5, 633.5));
  expect(
    tester.getRect(action),
    const Rect.fromLTRB(43.5, 339.5, 331.5, 387.5),
  );
  expect(action.hitTestable(), findsOneWidget);
}

void main() {
  group('Field preview frame', () {
    for (final post in [true, false]) {
      for (final height in [167.0, 168.0, 169.0]) {
        testWidgets(
          '${post ? 'Post' : 'Request'} footer ${height >= 168 ? 'pins' : 'scrolls with the body'} at $height logical pixels',
          (tester) async {
            await exercisePreviewFooter(tester, post: post, height: height);
          },
        );
      }
      testWidgets(
        'opens the ${post ? 'Post' : 'Request'} preview from its Field node',
        (tester) async {
          final cubit = await _previewCubit(
            ConstellationField(
              loadedAt: DateTime.now().toUtc(),
              context: '',
              peers: const [ConstellationPerson(id: 'am', displayName: 'Анна')],
              edges: const [
                ConstellationTrustEdgeEntity(src: 'ego', dst: 'am', tier: 1),
              ],
              directContactIds: const ['am'],
              requests: post
                  ? []
                  : [
                      const ConstellationRequest(
                        id: _previewId,
                        authorId: 'am',
                        title: 'Починить забор',
                        status: 0,
                      ),
                    ],
              posts: post
                  ? [
                      ConstellationPost(
                        id: _previewId,
                        authorId: 'am',
                        rootExcerpt: 'Собрание во дворе',
                        lastActivityAt: DateTime.now().toUtc(),
                      ),
                    ]
                  : [],
            ),
          );
          addTearDown(cubit.close);
          await pumpConstellationBody(
            tester,
            cubit,
            size: kPhoneSurface,
            disableAnimations: true,
          );
          final node = find.byKey(TestIds.key(TestIds.graphNode(_previewId)));
          expect(node, findsOneWidget);
          expect(node.hitTestable(), findsOneWidget);
          await tester.tap(node);
          await tester.pumpAndSettle();
          final sheet = _sheet(post);
          expect(sheet, findsOneWidget);
          expect(
            _sharedPreviewFrame(post),
            findsOneWidget,
          );
        },
      );
      testWidgets(
        '${post ? 'Post' : 'Request'} preserves keyed phone controls and their layout',
        (tester) async {
          await exercisePreviewControls(tester, post: post);
        },
      );
    }
  });

  final l10n = lookupL10n(const Locale('en'));
  const ru = Locale('ru');
  final russian = lookupL10n(ru);

  testWidgets(
    'post preview header keeps the lifetime and Open post in place and dismisses once',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final now = DateTime.utc(2026, 9, 13, 12);
      RelativeTimestampTicker.debugClock = () => now;
      addTearDown(() => RelativeTimestampTicker.debugClock = null);
      var closes = 0;
      await _pumpPreviewSheet(
        tester,
        ConstellationPostPreviewSheet(
          post: ConstellationPost(
            id: 'Bpost',
            authorId: 'author',
            rootExcerpt: 'Собрание во дворе',
            lastActivityAt: now,
            expiresAt: now.add(const Duration(hours: 3)),
          ),
          authorDisplayName: 'Анна',
          onOpen: () {},
          onClose: () => closes++,
        ),
        locale: ru,
      );

      final sheet = find.byKey(const Key('constellation.post_preview'));
      expect(sheet, findsOneWidget);
      expect(
        find.byKey(const Key('constellation.post_preview.lifetime')),
        findsOneWidget,
      );
      final open = find.widgetWithText(
        FilledButton,
        russian.constellationOpenPost,
      );
      _expectPreviewGeometry(tester, sheet, open);
      final header = _previewHeader(sheet, russian.postCreateMenuPost);
      final close = _previewClose(tester, header);
      await tester.tap(close);
      await tester.pump();
      expect(closes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final hasClose in [true, false]) {
    testWidgets(
      hasClose
          ? 'request preview header keeps status before Close and the primary action in place'
          : 'request preview header omits Close without a callback',
      (tester) async {
        await usePhoneSurface(tester);
        var closes = 0;
        await _pumpPreviewSheet(
          tester,
          ConstellationRequestPreviewSheet(
            request: _request(id: 'Brequest', title: '  Починить забор  '),
            authorDisplayName: 'Анна',
            onPrimaryAction: () {},
            onShowForwardTreeOnField: () {},
            onClose: hasClose ? () => closes++ : null,
            now: DateTime.utc(2026, 9, 13, 12),
          ),
          locale: ru,
        );

        final sheet = find.byKey(const Key('constellation.request_preview'));
        final primary = find.byKey(
          const Key('constellation.request_preview.primary'),
        );
        expect(sheet, findsOneWidget);
        expect(primary, findsOneWidget);
        expect(
          find.byKey(const Key('constellation.request_preview.forward_tree')),
          findsOneWidget,
        );
        _expectPreviewGeometry(tester, sheet, primary);
        if (!hasClose) {
          expect(
            find.descendant(
              of: sheet,
              matching: find.byType(TenturaDismissButton),
            ),
            findsNothing,
          );
          expect(
            find.descendant(of: sheet, matching: find.byIcon(Icons.close)),
            findsNothing,
          );
        }
        final header = _previewHeader(sheet, 'Починить забор');
        final status = find.descendant(
          of: header,
          matching: find.byType(ConstellationRequestStatusMarker),
        );
        expect(status, findsOneWidget);
        if (hasClose) {
          final close = _previewClose(tester, header);
          expect(
            tester.getRect(status).right,
            lessThanOrEqualTo(tester.getRect(close).left),
          );
          expect(
            tester.getRect(status).bottom,
            greaterThan(tester.getRect(close).top),
          );
          expect(
            tester.getRect(status).top,
            lessThan(tester.getRect(close).bottom),
          );
          await tester.tap(close);
          await tester.pump();
          expect(closes, 1);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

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

  group('Request schedule display', () {
    for (final example in requestScheduleCases) {
      testWidgets('Field preview: ${example.name}', (tester) async {
        await _pumpPreviewSheet(
          tester,
          ConstellationRequestPreviewSheet(
            request: ConstellationRequest(
              id: 'ladder',
              authorId: 'author',
              title: 'Borrow a ladder',
              status: example.status.smallintValue,
              startAt: example.startAt,
              endAt: example.endAt,
              deadlineDate: example.deadlineDate,
            ),
            authorDisplayName: 'Ann',
            now: example.now,
          ),
        );

        expect(find.text('Borrow a ladder'), findsOneWidget);
        final label = find.text(example.schedule, findRichText: true);
        expect(label, findsOneWidget);
        if (example.quiet) {
          final context = tester.element(label);
          expect(
            tester.renderObject<RenderParagraph>(label).text.style?.color,
            isNot(
              isIn([
                Theme.of(context).colorScheme.error,
                context.tt.danger,
                context.tt.warn,
              ]),
            ),
            reason: 'A historical or absolute date is not an overdue warning.',
          );
          expect(find.text('Deadline passed'), findsNothing);
          expect(find.textContaining('due in'), findsNothing);
        }
      });
    }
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

    test('request label text and annotation contain no forbidden strings', () {
      final request = _request(
        id: 'r1',
        status: 8,
        held: ConstellationHeldState.offered,
        startAt: DateTime.utc(2026, 9, 13, 18),
      );
      _assertNoForbiddenCopy([
        constellationRequestLabelText(
          l10n,
          request,
          now: DateTime.utc(2026, 9, 13, 12),
        ),
        ?constellationHeldAnnotation(l10n, request),
      ]);
    });
  });

  group('held request annotation', () {
    testWidgets('held request preview shows annotation and stays visible', (
      tester,
    ) async {
      await _pumpPreview(
        tester,
        request: _request(id: 'held', held: ConstellationHeldState.offered),
      );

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

const _previewLocale = Locale('ru');
const _previewId = 'preview';
final _previewNow = DateTime.utc(2026, 9, 13, 12);
Finder _sheet(bool post) =>
    find.byKey(Key('constellation.${post ? 'post' : 'request'}_preview'));
Finder _sharedPreviewFrame(bool post) => sheetPart(
  'ConstellationPreviewSheetFrame',
  find.byType(
    post ? ConstellationPostPreviewSheet : ConstellationRequestPreviewSheet,
  ),
);
Finder _leadingAction(bool post) => post
    ? find.widgetWithText(
        FilledButton,
        lookupL10n(_previewLocale).constellationOpenPost,
      )
    : find.byKey(const Key('constellation.request_preview.primary'));

Future<void> exercisePreviewFooter(
  WidgetTester tester, {
  required bool post,
  required double height,
  Future<void> Function(WidgetTester, Offset, double)? scroll,
  Future<void> Function(WidgetTester, Finder)? tapAction,
}) async {
  await usePhoneSurface(tester);
  var opens = 0;
  await _pumpPreviewSheet(
    tester,
    post
        ? ConstellationPostPreviewSheet(
            post: ConstellationPost(
              id: _previewId,
              authorId: 'am',
              rootExcerpt: List.filled(12, 'Собрание во дворе').join(' '),
              lastActivityAt: _previewNow,
            ),
            authorDisplayName: 'Анна',
            onOpen: () => opens++,
            onClose: () {},
          )
        : ConstellationRequestPreviewSheet(
            request: _request(
              id: _previewId,
              title: 'Починить забор',
              needs: ['tools'],
            ),
            authorDisplayName: 'Анна',
            connectionThroughName: 'Борис',
            onPrimaryAction: () => opens++,
            onClose: () {},
            now: _previewNow,
          ),
    locale: _previewLocale,
    innerHeight: height,
  );
  expect(_sheet(post), findsOneWidget);
  final primary = _leadingAction(post);
  final header = find.byType(TenturaSheetHeader);
  final viewport = find.ancestor(of: header, matching: find.byType(Scrollable));
  final footerViewport = find.ancestor(
    of: primary,
    matching: find.byType(Scrollable),
  );
  expect(viewport, findsOneWidget);
  expect(footerViewport, findsOneWidget);
  final pinned = height >= 168;
  expect(
    identical(tester.element(viewport), tester.element(footerViewport)),
    !pinned,
  );
  final initialAction = tester.getRect(primary);
  final initialHeader = tester.getTopLeft(header);
  expect(primary.hitTestable(), pinned ? findsOneWidget : findsNothing);
  if (!pinned) {
    expect(initialAction.top, greaterThan(tester.getRect(viewport).bottom));
  }
  if (scroll != null) {
    await scroll(
      tester,
      tester.getCenter(viewport),
      pinned ? 38 : initialAction.center.dy - tester.getCenter(viewport).dy,
    );
    expect(tester.getTopLeft(header).dy, lessThan(initialHeader.dy));
    if (pinned) expect(tester.getRect(primary), initialAction);
    expect(primary.hitTestable(), findsOneWidget);
    await tapAction!(tester, primary);
    expect(opens, 1);
  }
  expect(tester.takeException(), isNull);
  expect(_sharedPreviewFrame(post), findsOneWidget);
}

Future<void> exercisePreviewControls(
  WidgetTester tester, {
  required bool post,
  Future<void> Function(WidgetTester, Finder)? tapAction,
}) async {
  await usePhoneSurface(tester);
  RelativeTimestampTicker.debugClock = () => _previewNow;
  addTearDown(() => RelativeTimestampTicker.debugClock = null);
  final taps = <String>[];
  final request = _request(id: _previewId, title: 'Починить забор');
  final postItem = ConstellationPost(
    id: _previewId,
    authorId: 'am',
    rootExcerpt: 'Собрание во дворе',
    lastActivityAt: _previewNow,
    expiresAt: _previewNow.add(const Duration(hours: 3)),
  );
  await _pumpPreviewSheet(
    tester,
    post
        ? ConstellationPostPreviewSheet(
            post: postItem,
            authorDisplayName: 'Анна',
            onOpen: () => taps.add('open'),
            onClose: () => taps.add('close'),
            onOpenParticipants: () => taps.add('participants'),
            onOpenForwardedThrough: () => taps.add('forwarded'),
          )
        : ConstellationRequestPreviewSheet(
            request: request,
            authorDisplayName: 'Анна',
            onPrimaryAction: () => taps.add('open'),
            onClose: () => taps.add('close'),
            onShowForwardTreeOnField: () => taps.add('tree'),
            onOpenParticipants: () => taps.add('participants'),
            onOpenForwardedThrough: () => taps.add('forwarded'),
            now: _previewNow,
          ),
    locale: _previewLocale,
    field: ConstellationField(
      loadedAt: _previewNow,
      context: '',
      peers: const [
        ConstellationPerson(id: 'am', displayName: 'Анна'),
        ConstellationPerson(id: 'bm', displayName: 'Борис'),
      ],
      requests: post ? [] : [request],
      posts: post ? [postItem] : [],
      memberWebs: const [
        ConstellationMemberWeb(
          beaconId: _previewId,
          personId: 'am',
          state: ConstellationMemberWebState.inside,
        ),
        ConstellationMemberWeb(
          beaconId: _previewId,
          personId: 'bm',
          state: ConstellationMemberWebState.forwarded,
        ),
      ],
    ),
  );
  final sheet = _sheet(post);
  final header = find.byType(TenturaSheetHeader);
  final actions = <String, Finder>{
    'open': _leadingAction(post),
    'participants': find.byKey(
      const Key('constellation.field_preview.participants'),
    ),
    'forwarded': find.byKey(const Key('constellation.field_preview.forwarded')),
    if (!post)
      'tree': find.byKey(
        const Key('constellation.request_preview.forward_tree'),
      ),
    'close': find.byType(TenturaDismissButton),
  };
  if (post) {
    expect(
      find.byKey(const Key('constellation.post_preview.lifetime')),
      findsOneWidget,
    );
  }
  final pin = find.byKey(TestIds.key(TestIds.constellationPinTarget));
  final hide = find.byKey(TestIds.key(TestIds.constellationHideFromField));
  expect(pin, findsOneWidget);
  expect(hide, findsOneWidget);
  final targets = [sheet, header, ...actions.values, pin, hide];
  // Chrome and the widget-test font differ in how Pin and Hide wrap.
  expectSheetBounds(tester, targets, [
    const Rect.fromLTRB(27.5, 33.5, 347.5, 633.5),
    const Rect.fromLTRB(43.5, 49.5, 331.5, 97.5),
    const Rect.fromLTRB(43.5, 339.5, 331.5, 387.5),
    if (post) ...const [
      Rect.fromLTRB(43.5, 191.5, 331.5, 237.5),
      Rect.fromLTRB(43.5, 249.5, 331.5, 295.5),
    ] else ...const [
      Rect.fromLTRB(43.5, 241.5, 331.5, 287.5),
      Rect.fromLTRB(43.5, 299.5, 331.5, 345.5),
      Rect.fromLTRB(43.5, 399.5, 331.5, 447.5),
    ],
    const Rect.fromLTRB(283.5, 49.5, 331.5, 97.5),
    if (kIsWeb) ...[
      Rect.fromLTRB(43.5, post ? 399.5 : 459.5, 181.5, post ? 447.5 : 507.5),
      Rect.fromLTRB(193.5, post ? 399.5 : 459.5, 331.5, post ? 447.5 : 507.5),
    ] else if (post) ...const [
      Rect.fromLTRB(43.5, 409.5, 181.5, 469.5),
      Rect.fromLTRB(193.5, 399.5, 331.5, 479.5),
    ] else ...const [
      Rect.fromLTRB(43.5, 469.5, 181.5, 529.5),
      Rect.fromLTRB(193.5, 459.5, 331.5, 539.5),
    ],
  ]);
  for (final action in actions.values) {
    expect(action.hitTestable(), findsOneWidget);
    if (tapAction == null) {
      await tester.tap(action);
    } else {
      await tapAction(tester, action);
    }
    await tester.pump();
  }
  expect(taps, actions.keys.toList());
  expect(tester.takeException(), isNull);
  expect(_sharedPreviewFrame(post), findsOneWidget);
}
