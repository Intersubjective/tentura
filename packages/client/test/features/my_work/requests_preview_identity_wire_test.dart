import 'dart:async';

import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/entity/beacon_activity_event_consts.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/my_work/data/repository/my_work_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';

import '../../support/alignment_expectations.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/count_badge_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/request_cover_fixture.dart';
import '../../support/request_schedule_cases.dart';
import '../../support/requests_media_slot.dart';
import '../../support/root_title_expectations.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../beacon_view/beacon_view_case_test_support.dart'
    show FakeBeaconDisplayRepository;
import 'my_work_test_support.dart';
import 'requests_title_test_support.dart';

const _requestId = 'Bladder000001';
const _title = 'Need a ladder';
const _otherAuthor = 'Ualice000001';

Map<String, Object?> _user(String id, String name) => {
  '__typename': 'user',
  'id': id,
  'display_name': name,
  'description': '',
  'scores': <Object>[],
};

Map<String, Object?> _aggregate(String type, [int count = 0]) => {
  '__typename': '${type}_aggregate',
  'aggregate': {'__typename': '${type}_aggregate_fields', 'count': count},
};

Map<String, Object?> _request({
  required DateTime now,
  String title = _title,
  bool own = true,
  bool admitted = false,
}) => {
  '__typename': 'beacon',
  'id': _requestId,
  'title': title,
  'description': '',
  'needs': '',
  'tags': '',
  'status': BeaconStatus.open.smallintValue,
  'kind': 0,
  'forward_policy': 0,
  'cover_source': 0,
  'is_discoverable': true,
  'viewer_can_forward': false,
  'created_at': now
      .subtract(const Duration(minutes: 20))
      .toUtc()
      .toIso8601String(),
  'updated_at': now
      .subtract(const Duration(minutes: 15))
      .toUtc()
      .toIso8601String(),
  'status_changed_at': now
      .subtract(const Duration(minutes: 15))
      .toUtc()
      .toIso8601String(),
  'beacon_images': <Object>[],
  'decision_admitted_helpers': <Object>[],
  'help_offers': <Object>[],
  'active_help_offers': <Object>[],
  'participant_help_offers': <Object>[],
  'post_draft_attachments': <Object>[],
  'admitted_helpers': [
    if (admitted)
      {
        '__typename': 'beacon_admitted_helper',
        'user': _user('Uhelper00001', 'Bob'),
      },
  ],
  'help_offers_aggregate': _aggregate('beacon_help_offer'),
  'unanswered_help_offers': _aggregate('beacon_help_offer'),
  'admitted_helpers_aggregate': _aggregate(
    'beacon_admitted_helper',
    admitted ? 1 : 0,
  ),
  'author': own
      ? _user(requestsTestViewerId, requestsTestViewerName)
      : _user(_otherAuthor, 'Alice'),
};

Future<void> _withRequestCard(
  WidgetTester tester,
  Map<String, Object?> request,
  FutureOr<void> Function(Finder card) check, {
  List<Map<String, Object?>> otherOffers = const [],
  bool own = true,
  DateTime? now,
  BeaconDisplayStatusDto? displayStatus,
  MyWorkBeaconAttention? requestAttention,
  Brightness brightness = Brightness.light,
  Map<String, Object?>? latestActivity,
  Locale locale = const Locale('en'),
  Size size = requestsPhone,
  double textScale = 1,
  int roomUnreadCount = 0,
}) async {
  final sent = <WireSent>[];
  final realtime = buildTestRealtimeSync();
  final attention = buildStubAttentionCase(
    realtimeSyncCase: realtime.case_,
    repository: StubAttentionRepository()
      ..myWorkAttentionResult = [?requestAttention],
  );
  addTearDown(realtime.port.dispose);
  addTearDown(attention.dispose);
  await tester.runAsync(
    () => withRemoteWire(
      {
        'MyWorkInit': {
          '__typename': 'query_root',
          'authoredNonArchived': [if (own) request],
          'helpOfferedNonArchived': [
            for (final offered in [if (!own) request, ...otherOffers])
              {
                '__typename': 'beacon_help_offer',
                'updated_at': offered['updated_at'],
                'message': 'I can lend one',
                'stake_state': 1,
                'beacon': {...offered, 'forward_edges': <Object>[]},
              },
          ],
          'obligationBeacons': <Object>[],
          'archivedIdHints': <Object>[],
        },
        if (roomUnreadCount > 0)
          'InboxRoomContextBatch': {
            'InboxRoomContextBatch': [
              {
                '__typename': 'v2_InboxRoomContextRow',
                'beaconId': _requestId,
                'isRoomMember': true,
                'roomUnreadCount': roomUnreadCount,
                'unreadRoom': 'discussion',
              },
            ],
          },
        'MyWorkLastActivityEvent': {
          '__typename': 'query_root',
          'myWorkLastActivityEvent': [
            {
              '__typename': 'v2_MyWorkLastActivityEventRow',
              'beaconId': _requestId,
              'id': 'publication-1',
              'type': BeaconActivityEventTypeBits.beaconPublished,
              'actorId': own ? requestsTestViewerId : _otherAuthor,
              'actorTitle': own ? requestsTestViewerName : 'Alice',
              'createdAt': request['created_at'],
              ...?latestActivity,
            },
          ],
        },
      },
      sent,
      (remote) async {
        final desk = MyWorkCubit(
          userId: requestsTestViewerId,
          myWorkCase: buildTestMyWorkCase(
            repo: MyWorkRepository(remote),
            roomHints: roomUnreadCount > 0
                ? BeaconRoomHintsRepository(remote)
                : null,
            attentionCase: attention,
            realtimeSyncCase: realtime.case_,
            displayRepo: FakeBeaconDisplayRepository(
              rows: [?displayStatus],
            ),
          ),
        );
        try {
          final loaded = await desk.stream
              .firstWhere((state) => state.firstLoadDone || state.hasError)
              .timeout(const Duration(seconds: 8));
          expect(loaded.loadError, isNull);
          expect(
            sent.map((entry) => entry.operationName),
            contains('MyWorkInit'),
          );
          await withClock(Clock.fixed(now ?? DateTime.now()), () async {
            await mountRequests(
              tester,
              desk,
              size: size,
              brightness: brightness,
              locale: locale,
              textScale: textScale,
            );
            expect(find.byType(MyWorkScreen), findsOneWidget);
            final title = find.text(request['title']! as String);
            expect(title, findsOneWidget);
            final card = find.ancestor(
              of: title,
              matching: find.byType(BeaconCardShell),
            );
            expect(card, findsOneWidget);
            await check(card);
          });
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await desk.close();
        }
      },
      useSeedAuth: kIsWeb,
    ),
  );
}

Finder _text(Finder card, String text) =>
    descendantOf(card, find.text(text, findRichText: true));

Finder _textContaining(Finder card, Pattern pattern) =>
    descendantOf(card, find.textContaining(pattern, findRichText: true));

void _expectTextRole(
  WidgetTester tester,
  Finder label,
  TextStyle Function(Color) role,
) {
  final actual = tester.renderObject<RenderParagraph>(label).text.style!;
  final expected = role(actual.color!);
  expect(actual.fontVariations, orderedEquals(expected.fontVariations!));
  expect(
    (
      actual.fontFamily,
      actual.fontSize,
      actual.fontWeight,
      actual.height,
      actual.letterSpacing,
    ),
    (
      expected.fontFamily,
      expected.fontSize,
      expected.fontWeight,
      expected.height,
      expected.letterSpacing,
    ),
  );
}

bool _hasFill(Widget widget, Color fill) => switch (widget) {
  ColoredBox(:final color) => color == fill,
  DecoratedBox(:final decoration) => switch (decoration) {
    BoxDecoration(:final color) => color == fill,
    ShapeDecoration(:final color) => color == fill,
    _ => false,
  },
  _ => false,
};

/// Exercise the same MyWorkInit response and mounted screen in Chrome.
Future<void> withOfferedRequest(
  WidgetTester tester,
  Future<void> Function(Finder card, String id) check,
) {
  final request = _request(now: DateTime.now(), own: false);
  return _withRequestCard(
    tester,
    request,
    own: false,
    (card) => check(card, _requestId),
  );
}

void main() {
  setUpRequestsTitleTests();
  setUpAll(loadBundledBodyFont);

  group('Request card status keeps words intact with unread messages', () {
    for (final (size, locale, scale) in const [
      (kNarrowPhoneSurface, Locale('en'), 2.0),
      (kNarrowPhoneSurface, Locale('ru'), 2.0),
      (kNarrowPhoneSurface, Locale('ru'), 1.3),
      (kPhoneSurface, Locale('ru'), 2.0),
    ]) {
      testWidgets(
        '${size.width.toInt()}×${size.height.toInt()} ${locale.languageCode} '
        'at $scale×',
        (tester) async {
          if (size == kPhoneSurface) await usePhoneSurface(tester);
          const unread = 23;
          final now = DateTime.utc(2026, 9, 10, 12);
          final l10n = lookupL10n(locale);
          await _withRequestCard(
            tester,
            _request(now: now, title: 'Ladder'),
            (card) {
              expect(tester.takeException(), isNull);
              expect(
                _text(card, l10n.myWorkUnreadCount(unread)),
                findsOneWidget,
              );
              final status = l10n.beaconPhaseLookingForHelpers;
              final label = _text(card, status);
              expect(label, findsOneWidget);
              final paragraph = tester.renderObject<RenderParagraph>(label);
              expect(paragraph.didExceedMaxLines, isFalse);
              for (final word in RegExp(r'\S+').allMatches(status)) {
                final boxes = paragraph.getBoxesForSelection(
                  TextSelection(baseOffset: word.start, extentOffset: word.end),
                );
                expect(
                  boxes.map((box) => box.top).toSet(),
                  hasLength(1),
                  reason: '«${word[0]}» must render whole in «$status»',
                );
              }
            },
            now: now,
            size: size,
            locale: locale,
            textScale: scale,
            roomUnreadCount: unread,
          );
        },
      );
    }
  });

  testWidgets(
    'the Request forwarding menu item replaces the old label on desktop',
    (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final now = DateTime.utc(2026, 9, 10, 12);
      for (final (size, locale, pointer) in [
        (kPhoneSurface, const Locale('ru'), PointerDeviceKind.touch),
        (requestsDesktop, const Locale('en'), PointerDeviceKind.mouse),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await _withRequestCard(
          tester,
          _request(now: now),
          (card) async {
            final more = descendantOf(card, find.byIcon(Icons.more_vert));
            expect(more.hitTestable(), findsOneWidget);
            await tester.tap(more, kind: pointer);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);

            final forwardItem = find.ancestor(
              of: find.byIcon(TenturaIcons.graph),
              matching: find.byType(TenturaMenuItemLabel),
            );
            expect(forwardItem, findsOneWidget);
            final labelFinder = descendantOf(forwardItem, find.byType(Text));
            expect(labelFinder, findsOneWidget);
            await tester.ensureVisible(labelFinder);
            await tester.pumpAndSettle();
            expect(labelFinder.hitTestable(), findsOneWidget);
            final label = tester.widget<Text>(labelFinder);
            final text = (label.data ?? label.textSpan?.toPlainText() ?? '')
                .trim();
            expect(text, isNotEmpty);
            if (locale.languageCode == 'ru') {
              expect(text, contains(RegExp('[А-Яа-яЁё]')));
            } else {
              expect(
                text,
                isNot(
                  matches(
                    RegExp(
                      r'\btrack(?:\s+of)?\s+forwards\b',
                      caseSensitive: false,
                    ),
                  ),
                ),
              );
            }
            expect(tester.takeException(), isNull);
          },
          now: now,
          locale: locale,
          size: size,
        );
      }
    },
  );

  group('Requests heading follows accessibility text size', () {
    for (final (surface, size, locale) in [
      ('desktop in English', requestsDesktop, const Locale('en')),
      ('desktop in Russian', requestsDesktop, const Locale('ru')),
      ('375×667 phone in English', kPhoneSurface, const Locale('en')),
      ('375×667 phone in Russian', kPhoneSurface, const Locale('ru')),
    ]) {
      for (final (previousScale, scale) in [(1.0, 1.3), (1.3, 2.0)]) {
        testWidgets('grows at $scale× on $surface', (tester) async {
          final phone = size == kPhoneSurface;
          if (phone) await usePhoneSurface(tester);
          await _withRequestCard(
            tester,
            _request(now: DateTime.utc(2026, 9, 10)),
            size: size,
            locale: locale,
            textScale: previousScale,
            (_) async {
              final heading = phone
                  ? descendantOf(requestsBar, find.byType(AppBar))
                  : requestsPageTitle;
              final previousHeight = tester.getSize(heading).height;

              tester.platformDispatcher.textScaleFactorTestValue = scale;
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              if (!phone) expect(requestsBar, findsNothing);
              final bounds = tester.getRect(heading);
              final title = titleIn(heading, lookupL10n(locale).myWork);
              expect(title.hitTestable(), findsOneWidget);
              expect(
                tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
                isFalse,
                reason: 'The localized Requests heading must not ellipsize.',
              );
              expect(titleFits(tester, title, bounds), isTrue);
              expect(
                bounds.height,
                greaterThan(previousHeight),
                reason:
                    'The heading must grow from $previousScale× to $scale×.',
              );
            },
          );
        });
      }
    }
  });

  testWidgets(
    'Request offer keeps its 48 dp hit area and opens the correct people tab',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      final now = DateTime.now();
      final request = _request(now: now, own: false);
      const earlierTitle = 'Need a drill';
      final earlier = _request(
        now: now.subtract(const Duration(hours: 2)),
        own: false,
        title: earlierTitle,
      )..['id'] = 'Bdrill0000001';
      await _withRequestCard(
        tester,
        request,
        own: false,
        otherOffers: [earlier],
        textScale: 1.3,
        (
          card,
        ) async {
          final offer = descendantOf(
            card,
            find.text(lookupL10n(const Locale('en')).myWorkViewOffer),
          );
          final action = find.ancestor(
            of: offer,
            matching: find.byType(TenturaTextAction),
          );
          final title = descendantOf(card, find.text(_title));
          expect(
            tester.getBottomLeft(card).dy,
            lessThanOrEqualTo(tester.getTopLeft(find.text(earlierTitle)).dy),
          );
          expect(_textContaining(card, 'Alice'), findsOneWidget);
          expect(
            tester.getBottomLeft(title).dy,
            lessThanOrEqualTo(tester.getTopLeft(action).dy),
          );
          final tt = tester.element(card).tt;
          expectGutters(
            Offset.zero & requestsPhone,
            tester.getRect(card),
            tt.screenHPadding,
          );
          // Footer actions end at the card's content edge, a lone one too
          // (#1625).
          expect(
            tester.getRect(action).right,
            closeTo(tester.getRect(card).right - tt.cardPadding.right, .01),
          );
          await tester.tap(offer);
          await tester.pump();
          final intent = navigator.named('openBeacon').single;
          expect(intent.args['id'], request['id']);
          expect(intent.args['entry'], kBeaconEntryMyWork);
          expect(intent.args['viewTab'], kBeaconViewTabPeople);
          expect(
            missedTargetEdges(tester, action),
            isEmpty,
            reason: 'The full 48 dp target belongs to View offer',
          );
        },
      );
    },
  );

  testWidgets('one Request with three help offers counts as one decision', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 9, 10, 12);
    const offerers = ['Uofferer0001', 'Uofferer0002', 'Uofferer0003'];
    await _withRequestCard(
      tester,
      {
        ..._request(now: now),
        'help_offers': [
          for (final id in offerers)
            {
              '__typename': 'beacon_help_offer',
              'offer_kind': 0,
              'user': _user(id, id),
            },
        ],
        'help_offers_aggregate': _aggregate('beacon_help_offer', 3),
        'unanswered_help_offers': _aggregate('beacon_help_offer', 3),
      },
      (card) {
        final tt = tester.element(card).tt;
        expectCountBadge(
          tester,
          badge: sectionHeaderCountBadge(L10nEn().myWorkSectionNeedsYou, '1'),
          count: '1',
          background: tt.attentionCounter,
          foreground: tt.onAttentionCounter,
        );
        expect(find.byType(BeaconCardShell), findsOneWidget);
        expect(find.text(L10nEn().myWorkSectionInProgress), findsNothing);
      },
      now: now,
      requestAttention: MyWorkBeaconAttention(
        beaconId: _requestId,
        unseenCount: 0,
        liveObligations: [
          for (final id in offerers)
            AttentionReceipt(
              id: 'offer-$id',
              category: 'coordination',
              kind: 'helpOfferSubmitted',
              priority: 'normal',
              title: id,
              body: 'I can lend one',
              actionUrl: '/#/',
              createdAt: now,
              collapsedCount: 1,
              presentationKey: 'help_offer_submitted',
              presentationPayloadJson: '{}',
              surface: AttentionSurface.myWork,
              beaconId: _requestId,
              targetEntityId: id,
              requiresAction: true,
            ),
        ],
      ),
    );
  });

  for (final brightness in Brightness.values) {
    for (final (size, locale, scale) in [
      (requestsPhone, const Locale('en'), 1.0),
      (requestsDesktop, const Locale('en'), 1.0),
      (kPhoneSurface, const Locale('ru'), 1.3),
    ]) {
      testWidgets(
        'Finished count and hint at ${size.width} ${locale.languageCode} '
        '${brightness.name}',
        (tester) async {
          final now = DateTime.utc(2026, 9, 10, 12);
          await _withRequestCard(
            tester,
            {
              ..._request(now: now),
              'status': BeaconStatus.closed.smallintValue,
            },
            (card) {
              final context = tester.element(card);
              final l10n = L10n.of(context)!;
              final tt = context.tt;
              final title = l10n.myWorkSectionFinished;
              expectCountBadge(
                tester,
                badge: sectionHeaderCountBadge(title, '1'),
                count: '1',
                background: tt.neutralCounter,
                foreground: tt.onNeutralCounter,
              );
              final hint = descendantOf(
                find.byType(TenturaSectionHeader),
                find.text(l10n.myWorkFinishedHint),
              );
              expect(hint, findsOneWidget);
              final paragraph = tester.renderObject<RenderParagraph>(hint);
              expect(paragraph.text.style?.color, tt.textMuted);
              expect(paragraph.didExceedMaxLines, isFalse);
              expect(
                tester.getTopLeft(hint).dy,
                greaterThanOrEqualTo(tester.getTopLeft(find.text(title)).dy),
              );
              expect(tester.takeException(), isNull);
            },
            now: now,
            size: size,
            locale: locale,
            textScale: scale,
            brightness: brightness,
          );
        },
      );
    }
  }

  group('Requests preview and logistics', () {
    testWidgets(
      'photo and chosen-icon Requests from the wire share one 56 px media slot '
      'and one title start',
      (tester) async {
        const categoryTitle = 'Need a drill';
        final now = DateTime.now();
        await cacheRequestCover(requestsTestViewerId);
        final category = {
          ..._request(now: now, own: false, title: categoryTitle),
          'id': 'Bdrill0000001',
          'cover_source': 1,
          'primary_need_slug': 'physical_help',
          'needs': 'physical_help',
          'hero_icon_id': 'heart',
        };
        await _withRequestCard(
          tester,
          {..._request(now: now), 'cover_image_id': requestCoverId},
          otherOffers: [category],
          (photoCard) {
            final categoryCard = find.ancestor(
              of: find.text(categoryTitle),
              matching: find.byType(BeaconCardShell),
            );
            expect(categoryCard, findsOneWidget);
            final tt = tester.element(photoCard).tt;
            // The slot comes from the design system, not a literal.
            final slot = compactMediaSlotOf(tester.element(photoCard));
            expect(slot, 56);
            final start = tt.cardPadding.left + slot + tt.avatarTextGap;
            double titleX(Finder card, String title) =>
                tester.getTopLeft(_text(card, title)).dx -
                tester.getTopLeft(card).dx;
            expect(titleX(photoCard, _title), closeTo(start, .5));
            expect(titleX(categoryCard, categoryTitle), closeTo(start, .5));

            final photo = descendantOf(photoCard, find.byType(TenturaPhoto));
            expect(photo, findsOneWidget);
            expect(tester.getSize(photo), Size.square(slot));
            expect(tester.widget<TenturaPhoto>(photo).fit, BoxFit.cover);

            final glyph = descendantOf(
              categoryCard,
              find.byType(BeaconIdentityNeutralGlyph),
            );
            expect(glyph, findsOneWidget);
            expect(
              descendantOf(glyph, find.byIcon(Icons.favorite)),
              findsOneWidget,
            );
            expect(tester.getSize(glyph), Size.square(tt.categoryTileSize));
            final identity = tester.getTopLeft(
              descendantOf(
                categoryCard,
                find.byType(BeaconRequestPreviewIdentity),
              ),
            );
            final centre = tester.getCenter(glyph);
            expect(centre.dx, closeTo(identity.dx + slot / 2, .5));
            expect(centre.dy, closeTo(identity.dy + slot / 2, .5));
          },
        );
      },
    );

    testWidgets(
      'Requests puts the short lifecycle above the title and no offers below',
      (tester) async {
        await _withRequestCard(
          tester,
          _request(now: DateTime.now()),
          (card) {
            final identity = descendantOf(
              card,
              find.byType(BeaconRequestPreviewIdentity),
            );
            expect(identity, findsOneWidget);
            final status = _text(identity, 'Ищем помощь');
            final title = _text(identity, _title);
            final noOffers = _text(card, 'Пока нет предложений');
            expect(status, findsOneWidget);
            expect(title, findsOneWidget);
            expect(noOffers, findsOneWidget);
            expect(_textContaining(card, 'ИЩЕМ ПОМОЩЬ'), findsNothing);
            expect(
              tester.getBottomLeft(status).dy,
              lessThanOrEqualTo(tester.getTopLeft(title).dy),
            );
            expect(
              tester.getBottomLeft(title).dy,
              lessThanOrEqualTo(tester.getTopLeft(noOffers).dy),
            );
            _expectTextRole(tester, status, TenturaText.eyebrow);
          },
          locale: const Locale('ru'),
          size: kPhoneSurface,
        );
      },
    );

    testWidgets('a short Request title uses card title typography', (
      tester,
    ) async {
      await _withRequestCard(tester, _request(now: DateTime.now()), (card) {
        final title = _text(card, _title);
        expect(title, findsOneWidget);
        _expectTextRole(tester, title, TenturaText.cardTitle);
      });
    });

    for (final (first, second) in [
      ('ladders', 'tools'),
      ('tools', 'ladders'),
    ]) {
      testWidgets('only $first appears when stored before $second', (
        tester,
      ) async {
        final now = DateTime.now();
        await _withRequestCard(
          tester,
          {
            ..._request(now: now),
            'tags': '$first,$second',
          },
          (card) {
            expect(_text(card, '#$first'), findsOneWidget);
            expect(_textContaining(card, second), findsNothing);
          },
          now: now,
          // A phone leaves the place and the tag to the Request itself.
          size: requestsDesktop,
        );
      });
    }

    testWidgets(
      'an own Request with only the viewer has no pile or publication byline',
      (
        tester,
      ) async {
        await _withRequestCard(tester, _request(now: DateTime.now()), (card) {
          expect(
            descendantOf(card, find.byType(BeaconInvolvedPeopleFacePile)),
            findsNothing,
          );
          expect(
            _textContaining(
              card,
              RegExp(r'Published\s*·\s*you', caseSensitive: false),
            ),
            findsNothing,
          );
        });
      },
    );

    testWidgets(
      'an earlier plan update keeps Enough help and the helper without freshness copy',
      (tester) async {
        final now = DateTime.now();
        final midnight = DateTime(now.year, now.month, now.day);
        // Use the viewer's actual day so the old wall-clock freshness path
        // sees a same-day update as well.
        final activityAt = midnight.add(now.difference(midnight) ~/ 2);
        final activityTime = activityAt.toUtc().toIso8601String();
        await _withRequestCard(
          tester,
          {
            ..._request(now: now, admitted: true),
            'status': BeaconStatus.enoughHelp.smallintValue,
            'created_at': now
                .subtract(const Duration(days: 2))
                .toUtc()
                .toIso8601String(),
            'updated_at': activityTime,
            'status_changed_at': now
                .subtract(const Duration(days: 1))
                .toUtc()
                .toIso8601String(),
          },
          (card) {
            final pile = descendantOf(
              card,
              find.byType(BeaconInvolvedPeopleFacePile),
            );
            expect(pile, findsOneWidget);
            final people = tester.widgetList<TenturaAvatar>(
              descendantOf(pile, find.byType(TenturaAvatar)),
            );
            expect(
              people.map((avatar) => avatar.profile.id),
              contains('Uhelper00001'),
            );
            final identity = descendantOf(
              card,
              find.byType(BeaconRequestPreviewIdentity),
            );
            expect(
              _textContaining(
                identity,
                RegExp(r'\bEnough help\b', caseSensitive: false),
              ),
              findsOneWidget,
            );
            expect(
              _textContaining(
                card,
                RegExp('active today', caseSensitive: false),
              ),
              findsNothing,
            );
          },
          now: now,
          latestActivity: {
            'id': 'plan-update-1',
            'type': BeaconActivityEventTypeBits.planUpdated,
            'createdAt': activityTime,
          },
          size: requestsDesktop,
        );
      },
    );

    testWidgets('a Request from someone else names the author exactly once', (
      tester,
    ) async {
      await _withRequestCard(
        tester,
        _request(now: DateTime.now(), own: false),
        (card) {
          final name = RegExp(r'\bAlice\b');
          final text = tester.widgetList<RichText>(_textContaining(card, name));
          expect(
            text.expand((label) => name.allMatches(label.text.toPlainText())),
            hasLength(1),
          );
        },
        own: false,
      );
    });

    testWidgets(
      'a finished Request uses one neutral tile despite having a cover and category',
      (
        tester,
      ) async {
        final now = DateTime.now();
        await cacheRequestCover(requestsTestViewerId);
        await _withRequestCard(
          tester,
          {
            ..._request(now: now),
            'status': BeaconStatus.closed.smallintValue,
            'cover_image_id': requestCoverId,
            'primary_need_slug': 'physical_help',
            'needs': 'physical_help',
          },
          (card) {
            final identity = descendantOf(
              card,
              find.byType(BeaconRequestPreviewIdentity),
            );
            expect(identity, findsOneWidget);
            expect(
              descendantOf(identity, find.byType(TenturaIdentityTileFrame)),
              findsOneWidget,
            );
            final fill = tester.element(identity).tt.finishedTile;
            expect(
              descendantOf(
                identity,
                find.byWidgetPredicate((w) => _hasFill(w, fill)),
              ),
              findsOneWidget,
            );
            expect(
              descendantOf(identity, find.byType(TenturaPhoto)),
              findsNothing,
            );
            expect(descendantOf(identity, find.byType(Image)), findsNothing);
          },
          size: requestsDesktop,
        );
      },
    );

    testWidgets(
      'Russian phone shows the complete lifecycle and dates at 1.3x',
      (tester) async {
        final now = DateTime(2026, 6, 1, 12);
        const address = 'Музейная площадь, 6';
        final start = DateTime(2026, 6, 15, 12);
        final end = DateTime(2026, 6, 17, 12);
        await _withRequestCard(
          tester,
          {
            ..._request(now: now, title: 'Нужна лестница'),
            'start_at': start.toUtc().toIso8601String(),
            'end_at': end.toUtc().toIso8601String(),
            'lat': 52.358,
            'long': 4.881,
            'address_label': address,
          },
          (card) {
            expectRussianPhoneTypography(tester, find.byType(MyWorkScreen));
            final day = DateFormat.MMMd('ru');
            for (final label in [
              _text(card, 'Ищем помощь'),
              _text(card, 'Пока нет предложений'),
              _text(card, '${day.format(start)} – ${day.format(end)}'),
              _text(card, address),
            ]) {
              expect(label, findsOneWidget);
              expect(
                tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
                isFalse,
              );
            }
            expect(tester.takeException(), isNull);
          },
          now: now,
          size: kPhoneSurface,
          locale: const Locale('ru'),
          textScale: 1.3,
        );
      },
    );
  });

  group('Request schedule display', () {
    for (final example in requestScheduleCases) {
      testWidgets('Requests list: ${example.name}', (tester) async {
        final review = example.status == BeaconStatus.reviewOpen;
        await _withRequestCard(
          tester,
          {
            ..._request(now: example.now),
            ...example.wireFields,
          },
          (card) {
            final label = _text(card, example.schedule);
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
                reason:
                    'A historical or absolute date is not an overdue warning.',
              );
              expect(_text(card, 'Deadline passed'), findsNothing);
              expect(_textContaining(card, 'due in '), findsNothing);
            }
            if (review) {
              expect(
                _textContaining(
                  card,
                  RegExp(r'Final check\s*·\s*2h 0m', caseSensitive: false),
                ),
                findsOneWidget,
              );
            }
          },
          now: example.now,
          displayStatus: review
              ? BeaconDisplayStatusDto(
                  beaconId: _requestId,
                  status: BeaconStatus.reviewOpen,
                  phase: BeaconCoordinationPhase.wrappingUp,
                  suggestedAction: BeaconPhasePrimaryAction.none,
                  slot2Kind: BeaconPhaseSlot2Kind.reviewCountdown,
                  tier: BeaconDisplayTier.coordination,
                  reviewClosesAt: example.now.add(const Duration(hours: 2)),
                )
              : null,
        );
      });
    }
  });
}
