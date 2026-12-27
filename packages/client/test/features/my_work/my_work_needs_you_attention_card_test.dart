import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_plan/domain/entity/plan_viewer_slice.dart';
import 'package:tentura/features/beacon_view/domain/use_case/beacon_view_case.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_view/beacon_view_case_test_support.dart';
import 'requests_title_test_support.dart';

final _now = DateTime.utc(2026, 12, 1, 12);
const _title = 'Garden cleanup';
const _quote = 'I can bring the tools';
const _longQuote =
    'I can bring the tools and arrange a trailer for the '
    'branches and sweep the paths and deliver all the extra soil to the '
    'community garden on the other side of town.';
const _longName = 'Alexandra van der Meulen and the Saturday Garden Crew';
const _offerers = [
  Profile(id: 'helper-z', displayName: 'Anna Visser'),
  Profile(id: 'helper-a', displayName: 'Borislav'),
  Profile(id: 'helper-m', displayName: 'Clara'),
];

DateTime _createdAt(int index) => _now.subtract(Duration(minutes: 16 + index));

AttentionReceipt _receipt(Profile offerer, int index, String message) =>
    AttentionReceipt(
      id: 'offer-${offerer.id}-$index',
      category: 'coordination',
      kind: 'helpOfferSubmitted',
      priority: 'normal',
      title: offerer.shownName,
      body: message,
      actionUrl: '/#/',
      createdAt: _createdAt(index),
      collapsedCount: 1,
      presentationKey: 'help_offer_submitted',
      presentationPayloadJson: '{}',
      surface: AttentionSurface.myWork,
      beaconId: 'review-0',
      actorUserId: offerer.id,
      targetEntityId: offerer.id,
      requiresAction: true,
    );

RequestsDeskStub _desk(
  int count, {
  String quote = _quote,
  bool longName = false,
  bool duplicateReceipt = false,
  String? latestMessage,
  Profile? latestMessageAuthor,
  DateTime? latestMessageAt,
}) {
  final loaded = loadedRequests(needsYou: 1);
  final initial = loaded.nonArchivedCards.single;
  final people = _offerers.take(count).toList();
  if (longName) people[0] = people[0].copyWith(displayName: _longName);
  final receipts = [
    for (final (index, offerer) in people.indexed)
      _receipt(offerer, index, index == 0 ? quote : 'Other offer $index'),
    if (duplicateReceipt) _receipt(people.first, count, 'Earlier offer'),
  ];
  return stubRequestsDesk(
    loaded.copyWith(
      nonArchivedCards: [
        initial.copyWith(
          beacon: initial.beacon.copyWith(
            title: _title,
            helpOfferCount: count,
            unansweredHelpOfferCount: count,
            helpOfferUsers: people,
          ),
          showReviewHelpOffersCta: true,
          roomLatestMessageText: latestMessage ?? '',
          roomLatestMessageAuthorId: latestMessageAuthor?.id ?? 'participant',
          roomLatestMessageAuthorName: latestMessageAuthor?.shownName ?? 'Mila',
          roomLatestMessageAt:
              latestMessageAt ?? _now.subtract(const Duration(minutes: 1)),
        ),
      ],
      attentionByBeacon: {
        initial.beaconId: MyWorkBeaconAttention(
          beaconId: initial.beaconId,
          unseenCount: 0,
          liveObligations: receipts,
        ),
      },
    ),
  );
}

class _PlanDesk extends RequestsDeskStub {
  _PlanDesk(super.initialState);

  final acknowledgements = <(String, int)>[];

  @override
  Future<void> planAck(String beaconId, int uptoSeq) async {
    acknowledgements.add((beaconId, uptoSeq));
  }
}

AttentionReceipt _planReceipt(String key, String kind, int index) =>
    AttentionReceipt(
      id: '$key-$index',
      category: 'coordination',
      kind: kind,
      priority: 'normal',
      title: 'Bring the tools',
      body: 'The plan has changed',
      actionUrl: '/#/',
      createdAt: _createdAt(index),
      collapsedCount: 1,
      presentationKey: key,
      presentationPayloadJson: '{}',
      surface: AttentionSurface.myWork,
      beaconId: 'review-0',
      requiresAction: true,
    );

_PlanDesk _planDesk({required bool withDueStep}) {
  final loaded = loadedRequests(needsYou: 1);
  final initial = loaded.nonArchivedCards.single;
  final desk = _PlanDesk(
    loaded.copyWith(
      nonArchivedCards: [
        initial.copyWith(
          beacon: initial.beacon.copyWith(title: _title),
          planSlice: PlanViewerSlice(
            pendingAck: PlanSlicePending(
              fromSeq: 3,
              headSeq: 4,
              changeCount: 1,
              actorNames: const {'steward': 'Mila'},
              actorIds: const ['steward'],
              stepIds: const {'future-step'},
              lastAt: _createdAt(0),
            ),
            current: withDueStep
                ? const PlanSliceStep(
                    stepId: 'current-step',
                    title: 'Collect the spades',
                  )
                : null,
          ),
        ),
      ],
      attentionByBeacon: {
        initial.beaconId: MyWorkBeaconAttention(
          beaconId: initial.beaconId,
          unseenCount: 0,
          liveObligations: [
            _planReceipt('plan_change_pending', 'planChangePending', 0),
            if (withDueStep) _planReceipt('plan_step_due', 'planStepDue', 1),
          ],
        ),
      },
    ),
  );
  addTearDown(desk.close);
  return desk;
}

FakeHelpOfferCoordinationRow _offerRow(Beacon beacon, Profile offerer) => (
  beaconId: beacon.id,
  userId: offerer.id,
  user: offerer,
  message: _quote,
  helpType: null,
  roleLabel: '',
  status: 0,
  withdrawReason: null,
  createdAt: _createdAt(0),
  updatedAt: _createdAt(0),
  editedAt: null,
  responseType: null,
  responseUpdatedAt: null,
  responseAuthorUserId: null,
  roomAccess: null,
  admissionAction: null,
  lastDeclineReason: null,
  lastRemoveReason: null,
  stakeState: 1,
  offerKind: 0,
  isDirectAuthorForward: false,
  authorSeenAt: null,
  backupDecisionPending: null,
);

final _card = find.ancestor(
  of: find.text(_title),
  matching: find.byType(BeaconCardShell),
);
final _inset = descendantOf(_card, find.byType(TenturaInsetBox));
final _buttons = descendantOf(_card, find.byType(FilledButton));
Finder _cardText(String text) =>
    descendantOf(_card, find.text(text, findRichText: true));
Finder _insetText(Pattern text) =>
    descendantOf(_inset, find.textContaining(text, findRichText: true));

Future<void> _pumpCard(
  WidgetTester tester,
  RequestsDeskStub desk, {
  required double width,
  TextDirection direction = TextDirection.ltr,
  double scale = 1,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(1440, 900);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<MyWorkCubit>.value(value: desk),
            BlocProvider<ProfileCubit>.value(value: GetIt.I<ProfileCubit>()),
            BlocProvider(create: (_) => ScreenCubit.local()),
          ],
          child: Scaffold(
            body: Directionality(
              textDirection: direction,
              child: Center(
                child: SizedBox(
                  width: width,
                  child: MyWorkCardRouter(
                    vm: desk.state.nonArchivedCards.single,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(_card, findsOneWidget);
  expect(tester.getSize(_card).width, closeTo(width, 0.1));
}

void main() {
  setUpRequestsTitleTests();
  setUp(() {
    RelativeTimestampTicker.debugClock = () => _now;
    addTearDown(() => RelativeTimestampTicker.debugClock = null);
  });

  group('Needs you attention card', () {
    for (final size in [requestsPhone, requestsDesktop]) {
      for (final brightness in Brightness.values) {
        testWidgets('Needs you paints attention surfaces at ${size.width} '
            'in ${brightness.name}', (tester) async {
          await mountRequests(
            tester,
            _desk(1),
            size: size,
            brightness: brightness,
          );
          expect(find.text(L10nEn().myWorkSectionNeedsYou), findsOneWidget);
          expect(_card, findsOneWidget);
          final tt = tester.element(_card).tt;
          final surface = descendantOf(
            descendantOf(_card, find.byType(TenturaTechCard)),
            find.byType(Material),
          ).first;
          expect(tester.widget<Material>(surface).color, tt.attentionContainer);
          expect(_inset, findsOneWidget);
          final painted = descendantOf(
            _inset,
            find.byWidgetPredicate(
              (w) => w is DecoratedBox && w.decoration is BoxDecoration,
            ),
          ).first;
          final decoration =
              tester.widget<DecoratedBox>(painted).decoration as BoxDecoration;
          expect(decoration.color, tt.attentionInset);
          final border = decoration.border;
          if (brightness == Brightness.dark) {
            expect(border, Border.all(color: tt.attentionInsetBorder));
          } else {
            final hasNoVisibleBorder =
                border == null ||
                border is Border &&
                    [
                      border.top,
                      border.right,
                      border.bottom,
                      border.left,
                    ].every(
                      (side) =>
                          side.style == BorderStyle.none || side.color.a == 0,
                    );
            expect(
              hasNoVisibleBorder,
              isTrue,
              reason: 'Light inset has no visible hairline',
            );
          }
        });
      }
    }

    for (final brightness in Brightness.values) {
      testWidgets('enabled review button uses attention colors in '
          '${brightness.name}', (tester) async {
        await mountRequests(tester, _desk(1), brightness: brightness);
        expect(_buttons, findsOneWidget);
        final context = tester.element(_buttons);
        final button = tester.widget<FilledButton>(_buttons);
        expect(button.onPressed, isNotNull);
        final surface = descendantOf(_buttons, find.byType(Material)).first;
        final label = descendantOf(
          _buttons,
          find.text('Review offer', findRichText: true),
        );
        expect(tester.widget<Material>(surface).color, context.tt.attention);
        expect(
          tester.renderObject<RenderParagraph>(label).text.style?.color,
          context.tt.onAttention,
        );
      });
    }

    for (final count in [1, 2, 3]) {
      testWidgets(
        '$count distinct offers have one review action and no Respond',
        (
          tester,
        ) async {
          final nav = registerFakeAppNavigator();
          final desk = _desk(count, duplicateReceipt: true);
          final beacon = desk.state.nonArchivedCards.single.beacon;
          if (count == 1) {
            final repo = TrackingBeaconRepository()
              ..fetchByIdHandler = (_) async => beacon;
            addTearDown(repo.dispose);
            GetIt.I
              ..registerSingleton<UiEffectPort>(FakeUiEffectPort())
              ..registerSingleton<BeaconViewCase>(
                buildTestBeaconViewCase(
                  beaconRepo: repo,
                  coordinationRepo: FakeBeaconViewCoordinationRepository(
                    rows: [_offerRow(beacon, _offerers.first)],
                  ),
                ),
              );
          }
          await mountRequests(tester, desk);
          expect(_card, findsOneWidget);
          expect(_cardText('Respond'), findsNothing);
          expect(_buttons, findsOneWidget);
          expect(
            descendantOf(
              _buttons,
              find.text(count == 1 ? 'Review offer' : 'Review offers ($count)'),
            ),
            findsOneWidget,
          );
          expect(_inset, findsOneWidget);
          if (count > 1) {
            expect(
              _cardText(count == 2 ? '+1 more offer' : '+2 more offers'),
              findsOneWidget,
            );
          }
          await tester.ensureVisible(_buttons);
          await tester.tap(_buttons);
          await tester.pumpAndSettle();
          if (count == 1) {
            expect(nav.intents, isEmpty);
            expect(
              find.byKey(
                TestIds.key(TestIds.helpOfferDecline(_offerers.first.id)),
              ),
              findsOneWidget,
            );
          } else {
            expect(nav.intents, hasLength(1));
            expect(nav.intents.single.method, 'openBeacon');
            expect(nav.intents.single.args, containsPair('id', beacon.id));
            expect(
              nav.intents.single.args,
              containsPair('viewTab', kBeaconViewTabHelpOffers),
            );
            expect(
              nav.intents.single.args,
              containsPair('peopleTabAttention', '1'),
            );
          }
        },
      );
    }

    testWidgets(
      'only the first offerer is previewed, with a wrapping identity',
      (
        tester,
      ) async {
        await _pumpCard(tester, _desk(3, longName: true), width: 358);
        expect(_inset, findsOneWidget);
        final avatars = descendantOf(_inset, find.byType(TenturaAvatar));
        expect(avatars, findsOneWidget);
        expect(
          tester.widget<TenturaAvatar>(avatars).profile.id,
          _offerers.first.id,
        );
        final identity = _insetText(_longName);
        expect(identity, findsOneWidget);
        expect(_insetText('offered help'), findsOneWidget);
        expect(_insetText(RegExp(r'\b16\s*m(?:in)?\b')), findsOneWidget);
        for (final other in _offerers.skip(1)) {
          expect(_insetText(other.shownName), findsNothing);
        }
        final paragraph = tester.renderObject<RenderParagraph>(identity);
        final lines = paragraph.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: _longName.length),
        );
        expect(lines.map((box) => box.top).toSet().length, greaterThan(1));
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a long offer quote is clipped to two lines', (tester) async {
      await _pumpCard(tester, _desk(1, quote: _longQuote), width: 358);
      final quote = _insetText(_longQuote);
      expect(quote, findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(quote);
      expect(paragraph.maxLines, 2);
      expect(paragraph.didExceedMaxLines, isTrue);
    });

    for (final (width, direction) in [
      (358.0, TextDirection.ltr),
      (900.0, TextDirection.ltr),
      for (final direction in TextDirection.values) ...[
        (719.0, direction),
        (720.0, direction),
      ],
    ]) {
      testWidgets(
        'preview and review placement at $width in ${direction.name}',
        (
          tester,
        ) async {
          await _pumpCard(tester, _desk(1), width: width, direction: direction);
          expect(_inset, findsOneWidget);
          final card = tester.getRect(_card);
          final title = tester.getRect(find.text(_title));
          final inset = tester.getRect(_inset);
          if (width < 720) {
            expect(inset.top, greaterThanOrEqualTo(title.bottom));
          } else {
            final ltr = direction == TextDirection.ltr;
            expect(
              inset.top,
              greaterThanOrEqualTo(title.bottom),
              reason: 'The decision stands under the text at every width',
            );
            expect(inset.left - card.left, closeTo(16, 1));
            expect(card.right - inset.right, closeTo(16, 1));
            expect(_buttons, findsOneWidget);
            final button = tester.getRect(_buttons);
            expect(button.top, greaterThanOrEqualTo(inset.bottom));
            expect(
              ltr ? button.right : button.left,
              closeTo(ltr ? inset.right : inset.left, 1),
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('the latest excerpt does not repeat the previewed offer', (
      tester,
    ) async {
      final offerer = _offerers.first;
      final chatLine = descendantOf(
        _card,
        find.textContaining(
          '${offerer.shownName}: $_quote',
          findRichText: true,
        ),
      );
      await _pumpCard(
        tester,
        _desk(1, latestMessage: _quote, latestMessageAuthor: offerer),
        width: 358,
      );
      expect(
        chatLine,
        findsOneWidget,
        reason: 'a later chat message is not the offer',
      );

      // Both projections now refer to the same submission, not just the same
      // words by the same person: the creation time matches the receipt too.
      await _pumpCard(
        tester,
        _desk(
          1,
          latestMessage: _quote,
          latestMessageAuthor: offerer,
          latestMessageAt: _createdAt(0),
        ),
        width: 358,
      );

      final quote = descendantOf(
        _card,
        find.textContaining(_quote, findRichText: true),
      );
      expect(
        quote,
        findsOneWidget,
        reason: 'show this offer only in its preview',
      );
      expect(_insetText(_quote), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final width in [358.0, 900.0]) {
      for (final scale in [1.3, 2.0]) {
        testWidgets('independent excerpt is muted, wraps to two lines and is '
            'title-aligned at $width and ${scale}x', (tester) async {
          // Same words as the offer, but another participant's chat message.
          await _pumpCard(
            tester,
            _desk(1, latestMessage: _quote),
            width: width,
            scale: scale,
          );
          final excerpt = descendantOf(
            _card,
            find.textContaining('Mila: $_quote', findRichText: true),
          );
          expect(excerpt, findsOneWidget);
          expect(_insetText(_quote), findsOneWidget);
          final paragraph = tester.renderObject<RenderParagraph>(excerpt);
          // Two lines, not one: a long name at large text keeps the age.
          expect(paragraph.maxLines, 2);
          expect(
            paragraph.text.style?.color,
            tester.element(excerpt).tt.textMuted,
          );
          expect(
            tester.getTopLeft(excerpt).dx,
            closeTo(tester.getTopLeft(find.text(_title)).dx, 1),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }

    for (final withDueStep in [false, true]) {
      final description = withDueStep
          ? 'the first plan decision is actionable and one more is counted'
          : 'a pending plan change keeps its own single acknowledgement action';
      testWidgets(description, (tester) async {
        final desk = _planDesk(withDueStep: withDueStep);
        await mountRequests(tester, desk);
        expect(_card, findsOneWidget);
        expect(find.text(L10nEn().myWorkSectionNeedsYou), findsOneWidget);
        final decisions = descendantOf(
          _card,
          find.byWidgetPredicate(
            (widget) =>
                widget is FilledButton ||
                widget is OutlinedButton ||
                widget is TextButton ||
                widget is ElevatedButton,
            description: 'labeled decision buttons, not the overflow icon',
          ),
        );
        expect(decisions, findsOneWidget);
        final l10n = L10n.of(tester.element(_card))!;
        expect(
          descendantOf(decisions, find.text(l10n.planActionAck)),
          findsOneWidget,
        );
        expect(
          _cardText('+1 more'),
          withDueStep ? findsOneWidget : findsNothing,
        );
        await tester.ensureVisible(decisions);
        await tester.tap(decisions);
        await tester.pump();
        expect(desk.acknowledgements, [
          (desk.state.nonArchivedCards.single.beaconId, 4),
        ]);
        final surface = descendantOf(
          descendantOf(_card, find.byType(TenturaTechCard)),
          find.byType(Material),
        ).first;
        expect(
          tester.widget<Material>(surface).color,
          tester.element(_card).tt.attentionContainer,
        );
      });
    }

    testWidgets('Russian review and remainder fit a short phone at 130% text', (
      tester,
    ) async {
      await mountRequests(
        tester,
        _desk(3),
        size: kPhoneSurface,
        locale: const Locale('ru'),
        textScale: 1.3,
      );
      expect(_card, findsOneWidget);
      expect(_buttons, findsOneWidget);
      final review = descendantOf(
        _buttons,
        find.textContaining(
          RegExp(r'(?=.*[А-Яа-яЁё])(?=.*\b3\b)'),
          findRichText: true,
        ),
      );
      final remainder = _insetText(RegExp(r'\+\s*2\s+[А-Яа-яЁё]+'));
      for (final label in [review, remainder]) {
        expect(label, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
          isFalse,
        );
      }
      expect(tester.takeException(), isNull);
    });

    for (final (surface, lines) in const [
      (kPhoneSurface, 1),
      (Size(1440, 900), 2),
    ]) {
      testWidgets('message and next step take at most $lines line(s) each at '
          '${surface.width}', (tester) async {
        const step =
            'Find a van for Saturday morning and ask the neighbours '
            'for a second one, then agree on who drives it back afterwards';
        final desk = _desk(1, latestMessage: _longQuote);
        final card = desk.state.nonArchivedCards.single;
        await mountRequests(
          tester,
          stubRequestsDesk(
            desk.state.copyWith(
              nonArchivedCards: [card.copyWith(roomCurrentLine: step)],
            ),
          ),
          size: surface,
        );
        int linesOf(String text) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find
                .descendant(
                  of: _card,
                  matching: find.textContaining(text, findRichText: true),
                )
                .first,
          );
          final tops = {
            for (final box in paragraph.getBoxesForSelection(
              TextSelection(
                baseOffset: 0,
                extentOffset: paragraph.text.toPlainText().length,
              ),
            ))
              if (box.top < paragraph.size.height - 1) box.bottom.round(),
          };
          return tops.length;
        }

        if (lines == 1) {
          expect(linesOf('Find a van'), 1);
          expect(find.text(L10nEn().itemShowMore), findsNothing);
          expect(linesOf('arrange a trailer'), 1);
        } else {
          expect(linesOf('Find a van'), greaterThan(1));
        }
        expect(_buttons, findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
