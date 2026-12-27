import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/request_attention_predicate.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/capability/ui/widget/forward_capability_chips.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_provenance.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart'
    show InboxState;
import 'package:tentura/features/inbox/ui/widget/attention_mini_card.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_indicators.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/unread_title_expectations.dart';
import '../../support/attachment_photo_fixture.dart';
import '../../support/filled_button_emphasis.dart';
import '../../support/request_schedule_cases.dart';
import '../../support/typography_expectations.dart';
import 'activity_offers_test_support.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

/// §9's "header + at most visibleCap mini-cards + footer + action row",
/// measured on compact (visibleCap 1) at 360 dp / 1.3x text with the worst
/// case this file builds: a two-line title, a near deadline, and a pinned
/// forward carrying a long note and its chips. Measured 458; the constant
/// leaves one line of headroom.
///
/// #189 rev 2 re-measured it at 504: the change line (a 48 dp tap target) and
/// the footer now always render, where `eventCap = 0` used to drop every
/// event — and «ещё N» with them — on a phone. Hiding nothing without a
/// visible hint costs those two lines.
///
/// The number is the floor of the guarantee, not the guarantee itself — what
/// §9 actually promises is that the height does not depend on how many events
/// the Request has, which the D-171-5b test asserts directly.
// 3 dp over the measured 548: the age of the forward and of the event each
// have a line of their own.
const double kCardCeiling360Scale13 = 551;

final _bai = Profile(id: 'u1', displayName: 'Bai Yue');
final _gleb = Profile(id: 'u2', displayName: 'Глеб');
final _mila = Profile(id: 'u3', displayName: 'Мила');
final _petr = Profile(id: 'u4', displayName: 'Пётр');

final _beacon = Beacon(
  id: 'b1',
  title: 'Наши требования',
  createdAt: DateTime.utc(2026, 6, 1),
  updatedAt: DateTime.utc(2026, 6, 18),
  author: const Profile(id: 'a1', displayName: 'Автор'),
  viewerCanForward: true,
);

AttentionReceipt _event({
  required String id,
  String kind = 'roomMessagePosted',
  String presentationKey = 'room_message_posted',
  String title = 'Мила',
  String body = 'Сообщение в комнате',
  String? actorUserId = 'u3',
  DateTime? createdAt,
  bool? personal,
  String? excerpt,
}) => AttentionReceipt(
  id: id,
  category: 'requestProgress',
  kind: kind,
  priority: 'normal',
  title: title,
  body: body,
  actionUrl: '/#/',
  createdAt: createdAt ?? DateTime.utc(2026, 6, 19, 16, 40),
  collapsedCount: 1,
  presentationKey: presentationKey,
  presentationPayloadJson: [
    '{"eventType":"$kind"',
    if (personal != null) ',"personal":$personal',
    if (excerpt != null) ',"excerpt":"$excerpt"',
    '}',
  ].join(),
  surface: AttentionSurface.activity,
  beaconId: 'b1',
  actorUserId: actorUserId,
);

InboxProvenance _provenance({
  List<InboxForwardSender> senders = const [],
  int? total,
  InboxLatestNoteForward? pinned,
}) => InboxProvenance(
  senders: senders,
  totalDistinctSenders: total ?? senders.length,
  strongestNotePreview: '',
  latestNoteForward: pinned,
);

final _pinnedForward = InboxLatestNoteForward(
  forwardId: 'f1',
  senderId: 'u1',
  displayName: 'Bai Yue',
  notePreview: 'Ты же с этим возился, глянь',
  forwardedAt: DateTime.utc(2026, 6, 19, 14),
  reasonSlugs: const ['transport', 'tools'],
);

Widget _host(
  Widget child, {
  Locale locale = const Locale('ru'),
  double textScaler = 1,
  Size size = const Size(360, 800),
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: locale,
  theme: TenturaTheme.light(),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: MediaQuery(
    data: MediaQueryData(
      size: size,
      textScaler: TextScaler.linear(textScaler),
    ),
    child: TenturaResponsiveScope(
      child: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: size.width, child: child),
        ),
      ),
    ),
  ),
);

RequestAttentionCard _pinnedCard({
  InboxProvenance? provenance,
  Future<void> Function()? onCantHelp,
  VoidCallback? onOfferHelp,
  VoidCallback? onForward,
  VoidCallback? onFollow,
  Map<String, Profile> actors = const {},
  // Deliberately non-none: "the pinned variant shows no chip" must be a
  // decision the variant makes, not the absence of a relation to show.
  RequestAttentionRelation relation = RequestAttentionRelation.helping,
  Beacon? beacon,
}) => RequestAttentionCard(
  beacon: beacon ?? _beacon,
  relation: relation,
  variant: RequestAttentionCardVariant.pinned,
  facts: const RequestAttentionFacts(
    requestId: 'b1',
    pendingForward: true,
  ),
  provenance: provenance ?? _provenance(pinned: _pinnedForward),
  actors: actors,
  onOpenBeacon: () {},
  onOpenTimeline: () {},
  onOfferHelp: onOfferHelp ?? () {},
  onForward: onForward ?? () {},
  onFollow: onFollow ?? () {},
  onCantHelp: onCantHelp,
);

Finder _cardContent(Finder matching) => find.descendant(
  of: find.byType(RequestAttentionCard),
  matching: matching,
);

Finder _insetFor(Finder content) => find.ancestor(
  of: content,
  matching: _cardContent(find.byType(TenturaInsetBox)),
);

Finder _buttonLabel<T extends ButtonStyleButton>(String label) => find.ancestor(
  of: _cardContent(find.text(label)),
  matching: _cardContent(find.bySubtype<T>()),
);

Finder _forwardedToYou() => _cardContent(
  find.bySemanticsLabel(RegExp('forwarded to you', caseSensitive: false)),
);

void _expectNoLegacyForwardIndicator() {
  expect(
    _cardContent(find.byKey(RequestAttentionCard.forYouIndicatorKey)),
    findsNothing,
  );
  expect(_cardContent(find.text('@', findRichText: true)), findsNothing);
}

TextStyle _effectiveTextStyle(Element element) {
  final text = element.widget as Text;
  return DefaultTextStyle.of(
    element,
  ).style.merge(text.style).merge(text.textSpan?.style);
}

void _expectTitleHierarchy(WidgetTester tester, Finder title, {Finder? note}) {
  final titleElement = tester.element(title);
  final token = TenturaText.cardTitle(titleElement.tt.text);
  final style = _effectiveTextStyle(titleElement);
  expect(style.fontSize, token.fontSize, reason: 'cardTitle');
  expect(style.fontWeight, token.fontWeight, reason: 'cardTitle');
  expect(style.height, token.height, reason: 'cardTitle');
  final noteElement = note == null ? null : tester.element(note);
  for (final element in _cardContent(find.byType(Text)).evaluate()) {
    if (identical(element, titleElement)) continue;
    final other = _effectiveTextStyle(element);
    if (identical(element, noteElement)) {
      // cardTitle and bodyLarge have equal size; weight distinguishes them.
      expect(other.fontSize, lessThanOrEqualTo(style.fontSize!));
      expect(other.fontWeight!.value, lessThan(style.fontWeight!.value));
    } else {
      expect(
        other.fontSize,
        lessThan(style.fontSize!),
        reason: element.widget.toStringShort(),
      );
    }
  }
}

Future<void> _pumpForwardedCard(
  WidgetTester tester,
  RequestAttentionCard card, {
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _host(card, size: size, locale: locale, textScaler: textScale),
  );
  await tester.pumpAndSettle();
  expect(find.byType(RequestAttentionCard), findsOneWidget);
}

void main() {
  setUpAll(loadBundledBodyFont);

  group('Pinned forwarded Request', () {
    testWidgets('an unanswered forward with no event preview announces '
        'the sender without a legacy badge or unread dot', (tester) async {
      // No event preview: attribution is carried by the forward itself.
      await _pumpForwardedCard(tester, _pinnedCard());

      expect(
        _cardContent(find.byKey(RequestAttentionIndicators.dotKey)),
        findsNothing,
      );
      _expectNoLegacyForwardIndicator();
      final row = _forwardedToYou();
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.textContaining(
            _pinnedForward.displayName,
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an unanswered forward has no dismiss control or @ badge '
        'and declining from overflow opens the rejection dialog', (
      tester,
    ) async {
      final inboxRepo = FakeInboxRepository();
      final attentionRepo = ActivityTestAttentionRepo(firstPage: const []);
      final offer = activityTestOffer(_beacon.id).copyWith(
        beacon: _beacon,
        provenance: _provenance(pinned: _pinnedForward),
      );
      wireActivityOffersV2(
        inbox: inboxRepo,
        attention: attentionRepo,
        items: [offer],
      );
      final boot = await bootActivityStream(
        inboxRepo: inboxRepo,
        attentionRepo: attentionRepo,
      );
      addTearDown(boot.dispose);
      final inbox = TestActivityInboxCubit(
        const InboxState(projectionLoaded: true),
      );
      addTearDown(inbox.close);
      await pumpActivityStream(
        tester,
        boot: boot,
        inbox: inbox,
        logicalSize: const Size(390, 844),
        locale: const Locale('ru'),
      );

      final card = find.byType(RequestAttentionCard);
      expect(card, findsOneWidget);
      final l10n = L10n.of(tester.element(card))!;
      final hadLegacyBadge = _cardContent(
        find.byKey(RequestAttentionCard.forYouIndicatorKey),
      ).evaluate().isNotEmpty;
      expect(_cardContent(find.byIcon(Icons.close)), findsNothing);
      expect(_cardContent(find.text('×')), findsNothing);
      expect(
        _cardContent(find.bySubtype<TenturaDismissButton>()),
        findsNothing,
      );
      expect(
        _cardContent(find.byKey(AttentionMiniCard.dismissKey)),
        findsNothing,
      );
      expect(
        _cardContent(find.byKey(RequestAttentionCard.clearAllKey)),
        findsNothing,
      );
      final decline = find.text(l10n.actionCantHelp);
      expect(decline, findsNothing);
      await tester.tap(
        _cardContent(find.byKey(RequestAttentionCard.overflowKey)),
      );
      await pumpActivityFrames(tester);
      expect(decline.hitTestable(), findsOneWidget);
      await tester.tap(decline);
      await pumpActivityFrames(tester);
      // The menu sheet swallows taps for a moment after it closes (#684).
      await tester.pump(kTenturaSheetCloseTapShield);

      final dialog = find.widgetWithText(
        AlertDialog,
        l10n.rejectionDialogTitle,
      );
      expect(dialog, findsOneWidget);
      const message = 'Не смогу на этой неделе';
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        message,
      );
      await tester.tap(
        find.descendant(of: dialog, matching: find.text(l10n.buttonOk)),
      );
      await pumpActivityFrames(tester);
      expect(dialog, findsNothing);
      expect(inbox.rejected, [(beaconId: offer.beaconId, message: message)]);
      expect(
        hadLegacyBadge,
        isFalse,
        reason: 'the pending card has no @ badge',
      );
    });

    testWidgets('the latest note sender and age lead the title and are '
        'announced as a forward without an @ glyph', (tester) async {
      final now = _pinnedForward.forwardedAt!.add(const Duration(hours: 2));
      RelativeTimestampTicker.debugClock = () => now;
      addTearDown(() => RelativeTimestampTicker.debugClock = null);
      await _pumpForwardedCard(
        tester,
        _pinnedCard(
          provenance: _provenance(
            senders: const [
              InboxForwardSender(id: 'u2', displayName: 'Gleb', mr: 9),
              InboxForwardSender(id: 'u1', displayName: 'Bai Yue', mr: 1),
            ],
            pinned: _pinnedForward,
          ),
          actors: {'u1': _bai},
        ),
      );

      final title = _cardContent(find.text(_beacon.title));
      final sender = _cardContent(
        find.textContaining('Bai Yue', findRichText: true),
      );
      expect(sender, findsOneWidget);
      expect(
        tester.getTopLeft(sender).dy,
        lessThan(tester.getTopLeft(title).dy),
      );
      final row = _forwardedToYou();
      expect(row, findsOneWidget);
      expect(find.descendant(of: row, matching: sender), findsOneWidget);
      final context = tester.element(title);
      final age = find.descendant(
        of: row,
        matching: find.textContaining(
          L10n.of(context)!.relativeTimeCompactHours(2),
          findRichText: true,
        ),
      );
      expect(age, findsOneWidget);
      // Under the name, at the start of its column.
      expect(
        tester.getTopLeft(age).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(sender).dy),
      );
      expect(
        tester.getTopLeft(age).dx,
        closeTo(tester.getTopLeft(sender).dx, 0.5),
      );
      final avatar = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is TenturaAvatar && w.profile.id == _bai.id,
        ),
      );
      expect(avatar, findsOneWidget);
      expect(tester.getSize(avatar), const Size.square(40));
      _expectNoLegacyForwardIndicator();
    });

    testWidgets('a pinned forward insets its note above the preview, while '
        'a grouped forward keeps its event mini-cards', (tester) async {
      final cleared = <String>[];
      const message = 'I can bring the spare straps';
      final personalUpdate = _event(
        id: 'grouped-update',
        personal: true,
        excerpt: message,
      );
      await _pumpForwardedCard(
        tester,
        RequestAttentionCard(
          beacon: _beacon,
          facts: const RequestAttentionFacts(
            requestId: 'b1',
            unclearedOptionalEvents: 1,
          ),
          provenance: _provenance(pinned: _pinnedForward),
          eventTotal: 1,
          eventsPreview: [personalUpdate],
          actors: {'u1': _bai, 'u3': _mila},
          onOpenBeacon: () {},
          onOpenTimeline: () {},
          onClearEvent: cleared.add,
          onOfferHelp: () {},
          onForward: () {},
          onFollow: () {},
        ),
        size: const Size(900, 900),
      );
      final groupedQuote = find.widgetWithText(
        AttentionMiniCard,
        _pinnedForward.notePreview,
      );
      expect(groupedQuote, findsOneWidget);
      final groupedEvent = find.widgetWithText(
        AttentionMiniCard,
        '${_mila.displayName}: $message',
      );
      expect(groupedEvent, findsOneWidget);
      expect(find.text('Offer help'), findsNothing);
      expect(find.text('Forward'), findsNothing);
      expect(find.text('Follow'), findsNothing);
      await tester.tap(
        find.descendant(
          of: groupedEvent,
          matching: find.byKey(AttentionMiniCard.dismissKey),
        ),
      );
      await tester.pumpAndSettle();
      expect(cleared, [personalUpdate.id]);

      await _pumpForwardedCard(tester, _pinnedCard());
      final note = _cardContent(find.text(_pinnedForward.notePreview));
      expect(note, findsOneWidget);
      final quote = _insetFor(note);
      expect(quote, findsOneWidget);
      final title = _cardContent(find.text(_beacon.title));
      final preview = _insetFor(title);
      expect(preview, findsOneWidget);
      expect(
        tester.getRect(quote).bottom,
        lessThanOrEqualTo(tester.getRect(preview).top),
      );
      final context = tester.element(note);
      final style = _effectiveTextStyle(context);
      final body = TenturaText.bodyLarge(context.tt.text);
      expect(style.fontSize, body.fontSize);
      expect(style.fontWeight, body.fontWeight);
      expect(style.height, body.height);
      expect(tester.widget<Text>(note).maxLines, 3);
      _expectTitleHierarchy(tester, title, note: note);
    });

    testWidgets('without a note, the first sender leads a single preview '
        'with a category tile, author and date', (tester) async {
      const author = Profile(id: 'a1', displayName: 'Anna Visser');
      // Sunday 8 Dec in the viewer's time zone, with no later edit.
      final requestDay = DateTime(2024, 12, 8, 12);
      final beacon = _beacon.copyWith(
        author: author,
        createdAt: requestDay,
        updatedAt: requestDay,
        needs: const {'transport'},
        primaryNeedSlug: 'transport',
      );
      await _pumpForwardedCard(
        tester,
        _pinnedCard(
          beacon: beacon,
          // The card fixture defaults to a note-bearing forward; this one
          // has only sender identities and no latest note.
          provenance: const InboxProvenance(
            senders: [
              InboxForwardSender(id: 'u1', displayName: 'Bai Yue', mr: 9),
              InboxForwardSender(id: 'u2', displayName: 'Gleb', mr: 1),
            ],
            totalDistinctSenders: 2,
            strongestNotePreview: '',
          ),
        ),
      );

      final title = _cardContent(find.text(beacon.title));
      expect(title, findsOneWidget);
      _expectTitleHierarchy(tester, title);
      expect(tester.widget<Text>(title).maxLines, 2);

      final sender = _cardContent(
        find.textContaining('Bai Yue', findRichText: true),
      );
      expect(sender, findsOneWidget);
      expect(
        tester.getTopLeft(sender).dy,
        lessThan(tester.getTopLeft(title).dy),
      );
      final preview = _insetFor(title);
      expect(preview, findsOneWidget);
      expect(
        _cardContent(find.byType(TenturaInsetBox)),
        findsOneWidget,
        reason: 'only the Request preview remains; no note inset is rendered',
      );
      expect(find.text(_pinnedForward.notePreview), findsNothing);
      final tile = find.descendant(
        of: preview,
        matching: find.byType(TenturaIdentityTileFrame),
      );
      expect(tile, findsOneWidget);
      expect(tester.getSize(tile), const Size.square(44));
      expect(
        tester.getRect(tile).right,
        lessThanOrEqualTo(tester.getRect(title).left),
      );
      expect(_cardContent(find.byType(TenturaPhoto)), findsNothing);

      final avatar = find.descendant(
        of: preview,
        matching: find.byWidgetPredicate(
          (w) => w is TenturaAvatar && w.profile.id == author.id,
        ),
      );
      expect(avatar, findsOneWidget);
      expect(tester.getSize(avatar), const Size.square(20));
      final meta = find.descendant(
        of: preview,
        matching: find.textContaining(
          RegExp(r'Anna Visser.*Sun.*(?:Dec\w*\s+8\b|8\s+Dec\w*)'),
          findRichText: true,
        ),
      );
      expect(
        meta,
        findsOneWidget,
        reason:
            'the Request date appears beside the author, not the forward age',
      );
      expect(
        tester.getCenter(avatar).dy,
        closeTo(tester.getCenter(meta).dy, 1),
      );
    });

    testWidgets(
      'a photo leads the two-line Request title in a square preview',
      (
        tester,
      ) async {
        final image = ImageEntity(
          id: 'preview-photo',
          authorId: _beacon.author.id,
          imageBytes: testAttachmentPhoto().bytes,
          width: 400,
          height: 300,
        );
        await _pumpForwardedCard(
          tester,
          _pinnedCard(
            beacon: _beacon.copyWith(images: [image], coverImageId: image.id),
          ),
        );

        final title = _cardContent(find.text(_beacon.title));
        expect(tester.widget<Text>(title).maxLines, 2);
        final photo = _cardContent(find.byType(TenturaPhoto));
        expect(photo, findsOneWidget);
        expect(
          find.descendant(of: _insetFor(title), matching: photo),
          findsOneWidget,
        );
        expect(tester.getSize(photo), const Size.square(64));
        expect(
          tester.getRect(photo).right,
          lessThanOrEqualTo(tester.getRect(title).left),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('the three visible actions call their own callbacks and '
        'only Offer help is filled', (tester) async {
      final calls = <String>[];
      await _pumpForwardedCard(
        tester,
        _pinnedCard(
          onOfferHelp: () => calls.add('offer'),
          onForward: () => calls.add('forward'),
          onFollow: () => calls.add('follow'),
        ),
      );
      for (final label in ['Offer help', 'Forward', 'Follow']) {
        final action = _cardContent(find.text(label));
        expect(action.hitTestable(), findsOneWidget);
        await tester.tap(action);
        await tester.pumpAndSettle();
      }
      expect(calls, ['offer', 'forward', 'follow']);
      final buttons = _cardContent(
        find.byWidgetPredicate((w) => w is FilledButton),
      );
      expect(buttons, findsOneWidget);
      expect(
        find.descendant(of: buttons, matching: find.text('Offer help')),
        findsOneWidget,
      );
      final button = tester.widget<FilledButton>(buttons);
      final context = tester.element(buttons);
      const tonal = FilledButton.tonal(onPressed: null, child: SizedBox());
      expect(
        filledButtonEmphasis(button, context),
        isNot(filledButtonEmphasis(tonal, context)),
        reason: 'Offer help is a filled primary, not a tonal action',
      );
    });

    testWidgets('at regular phone text size the icon actions start the row '
        'and Offer help ends it', (tester) async {
      await _pumpForwardedCard(tester, _pinnedCard());
      final forward = _buttonLabel<TextButton>('Forward');
      final follow = _buttonLabel<TextButton>('Follow');
      final offer = _buttonLabel<FilledButton>('Offer help');
      for (final secondary in [forward, follow]) {
        expect(secondary, findsOneWidget);
        expect(
          find.descendant(of: secondary, matching: find.byType(Icon)),
          findsOneWidget,
        );
        expect(
          tester.getCenter(secondary).dy,
          closeTo(tester.getCenter(offer).dy, 1),
        );
      }
      final preview = tester.getRect(_insetFor(find.text(_beacon.title)));
      expect(tester.getRect(forward).left, closeTo(preview.left, 1));
      expect(
        tester.getRect(forward).right,
        lessThanOrEqualTo(tester.getRect(follow).left),
      );
      expect(
        tester.getRect(follow).right,
        lessThan(tester.getRect(offer).right),
      );
      expect(tester.getRect(offer).right, closeTo(preview.right, 1));
    });

    testWidgets('at 360 px and 130% Russian text, Offer help keeps its '
        'label on a full-width second row', (tester) async {
      await _pumpForwardedCard(
        tester,
        _pinnedCard(),
        size: const Size(360, 800),
        locale: const Locale('ru'),
        textScale: 1.3,
      );
      final forward = _buttonLabel<TextButton>('Переслать');
      final follow = _buttonLabel<TextButton>('Следить');
      final offer = _buttonLabel<FilledButton>('Предложить помощь');
      expect(tester.takeException(), isNull);
      expect(offer, findsOneWidget);
      final label = _cardContent(find.text('Предложить помощь'));
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        isFalse,
      );
      expect(
        tester.getRect(offer).top,
        greaterThan(tester.getRect(forward).bottom),
      );
      expect(
        tester.getRect(offer).top,
        greaterThan(tester.getRect(follow).bottom),
      );
      final card = tester.getRect(find.byType(RequestAttentionCard));
      final padding = tester.element(offer).tt.cardPadding;
      expect(tester.getRect(offer).left, closeTo(card.left + padding.left, 1));
      expect(
        tester.getRect(offer).right,
        closeTo(card.right - padding.right, 1),
      );
    });
  });

  group('Request schedule display', () {
    for (final (case_, label) in [
      for (final example in requestScheduleCases)
        if (example.startAt == null && example.deadlineDate == null)
          (example, example.overdue ? 'Ended' : '<1h'),
    ]) {
      testWidgets('compact countdown pill: ${case_.name}', (tester) async {
        // The existing timed pill reads the wall clock. Anchor these two
        // cases to that clock, preserving the 30-minute and zero offsets.
        final now = DateTime.now();
        final beacon = _beacon.copyWith(
          title: 'Borrow a ladder',
          startAt: null,
          deadlineDate: null,
          endAt: now.add(case_.endAt.difference(case_.now)),
        );
        await withClock(Clock.fixed(now), () async {
          await tester.pumpWidget(
            _host(
              _pinnedCard(beacon: beacon),
              locale: const Locale('en'),
            ),
          );
          await tester.pumpAndSettle();
        });

        expect(find.text('Borrow a ladder'), findsOneWidget);
        final header = find.byKey(RequestAttentionCard.headerKey);
        expect(header, findsOneWidget);
        expect(
          find.descendant(
            of: header,
            matching: find.textContaining(label, findRichText: true),
          ),
          findsOneWidget,
        );
      });
    }
  });

  testWidgets('a forward note renders on the primary surface (A7 guard)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(_pinnedCard(actors: {'u1': _bai})),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RequestAttentionCard), findsOneWidget);
    expect(find.text('Ты же с этим возился, глянь'), findsOneWidget);
    expect(find.textContaining('Bai Yue', findRichText: true), findsOneWidget);
  });

  testWidgets(
    'capability chips stay with the forward note, never the preview',
    (
      tester,
    ) async {
      await tester.pumpWidget(_host(_pinnedCard(actors: {'u1': _bai})));
      await tester.pumpAndSettle();

      final quote = _insetFor(find.text(_pinnedForward.notePreview));
      final preview = _insetFor(find.text(_beacon.title));
      expect(quote, findsOneWidget);
      expect(preview, findsOneWidget);
      expect(
        find.descendant(
          of: quote,
          matching: find.byType(ForwardCapabilityChips),
        ),
        findsOneWidget,
        reason: 'the chips describe why the forwarder chose you',
      );
      expect(
        find.descendant(
          of: preview,
          matching: find.byType(ForwardCapabilityChips),
        ),
        findsNothing,
        reason: 'the chips describe the forward, not the Request',
      );
    },
  );

  testWidgets('the first slot is the latest note-bearing forward (D-171-5a)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        RequestAttentionCard(
          beacon: _beacon,
          variant: RequestAttentionCardVariant.grouped,
          facts: const RequestAttentionFacts(
            requestId: 'b1',
            unclearedOptionalEvents: 2,
          ),
          // MR order puts a different sender first, and a newer note-less
          // event exists — neither may take the pinned slot.
          provenance: _provenance(
            senders: [
              const InboxForwardSender(id: 'u2', displayName: 'Глеб', mr: 9),
              const InboxForwardSender(id: 'u1', displayName: 'Bai Yue', mr: 1),
            ],
            pinned: _pinnedForward,
          ),
          eventTotal: 2,
          eventsPreview: [
            _event(id: 'e1', createdAt: DateTime.utc(2026, 6, 19, 18)),
          ],
          actors: {'u1': _bai, 'u2': _gleb, 'u3': _mila},
          onOpenBeacon: () {},
          onOpenTimeline: () {},
        ),
        size: const Size(900, 900),
      ),
    );
    await tester.pumpAndSettle();

    final cards = find.byType(AttentionMiniCard);
    expect(cards, findsWidgets);
    final first = tester.widgetList<AttentionMiniCard>(cards).first;
    expect(first.kind, AttentionMiniCardKind.forward);
    expect(first.quotedBody, 'Ты же с этим возился, глянь');
    expect(first.actor?.id, 'u1');
  });

  testWidgets('a Request shows five forwarders in notes and a pile', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        RequestAttentionCard(
          beacon: _beacon,
          facts: const RequestAttentionFacts(requestId: 'b1'),
          provenance: _provenance(
            senders: [
              const InboxForwardSender(
                id: 'u1',
                displayName: 'Bai Yue',
                mr: 4,
                notePreview: 'Ты же с этим возился, глянь',
              ),
              // A second note, from somebody other than the pinned sender:
              // it may never be folded into the count either.
              const InboxForwardSender(
                id: 'u2',
                displayName: 'Глеб',
                mr: 3,
                notePreview: 'Могу дать прицеп на выходных',
              ),
              const InboxForwardSender(id: 'u3', displayName: 'Мила', mr: 2),
              const InboxForwardSender(id: 'u4', displayName: 'Пётр', mr: 1),
            ],
            total: 5,
            pinned: _pinnedForward,
          ),
          actors: {'u1': _bai, 'u2': _gleb, 'u3': _mila, 'u4': _petr},
          onOpenBeacon: () {},
          onOpenTimeline: () {},
        ),
        size: const Size(900, 900),
      ),
    );
    await tester.pumpAndSettle();

    // Every note keeps its own mini-card — the pinned one and the other.
    expect(find.text('Ты же с этим возился, глянь'), findsOneWidget);
    expect(find.text('Могу дать прицеп на выходных'), findsOneWidget);
    // Two note-less senders plus the one the window never reached ⇒ one line,
    // and the two note-bearing senders are not in it.
    final line = find.byKey(RequestAttentionCard.moreForwardedKey);
    expect(line, findsOneWidget);
    expect(find.text('Переслали ещё 3'), findsOneWidget);
    expect(
      find.descendant(of: line, matching: find.text('+1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: line, matching: find.byType(TenturaAvatar)),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: line, matching: find.byType(TenturaAvatarStack)),
      findsOneWidget,
    );
  });

  testWidgets('with no note above it, the line names the forwarder', (
    tester,
  ) async {
    Future<void> pump(List<InboxForwardSender> senders) => tester.pumpWidget(
      _host(
        RequestAttentionCard(
          key: ValueKey(senders.map((s) => s.id).join()),
          beacon: _beacon,
          facts: const RequestAttentionFacts(requestId: 'b1'),
          provenance: _provenance(senders: senders, total: senders.length),
          onOpenBeacon: () {},
          onOpenTimeline: () {},
        ),
      ),
    );

    await pump(const [
      InboxForwardSender(id: 'u3', displayName: 'Мила', mr: 2),
    ]);
    await tester.pumpAndSettle();
    // Not «ещё 1» — there is nothing above it to be more than.
    expect(find.text('Переслано: Мила'), findsOneWidget);

    await pump(const [
      InboxForwardSender(id: 'u3', displayName: 'Мила', mr: 2),
      InboxForwardSender(id: 'u4', displayName: 'Пётр', mr: 1),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Переслано: Мила и ещё 1'), findsOneWidget);

    // The author forwarding their own Request is already «От Автор».
    await pump(const [
      InboxForwardSender(id: 'a1', displayName: 'Автор', mr: 1),
    ]);
    await tester.pumpAndSettle();
    expect(find.byKey(RequestAttentionCard.moreForwardedKey), findsNothing);
    expect(find.textContaining('Автор', findRichText: true), findsOneWidget);
  });

  testWidgets('«Ещё N в хронологии» opens the Timeline and never grows the '
      'card (D-171-5b)', (tester) async {
    var timeline = 0;
    Widget build() => _host(
      RequestAttentionCard(
        beacon: _beacon,
        facts: const RequestAttentionFacts(
          requestId: 'b1',
          unclearedOptionalEvents: 5,
        ),
        eventTotal: 5,
        eventsPreview: [
          _event(id: 'e1'),
          _event(id: 'e2'),
          _event(id: 'e3'),
        ],
        actors: {'u3': _mila},
        onOpenBeacon: () {},
        onOpenTimeline: () => timeline++,
        onClearEvent: (_) {},
      ),
    );

    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    final before = tester.getSize(find.byType(RequestAttentionCard)).height;
    final more = find.byKey(RequestAttentionCard.footerTimelineKey);
    expect(more, findsOneWidget);
    // Three general events make one change line; the other four are hidden.
    expect(find.text('Ещё 4 в хронологии ›'), findsOneWidget);

    await tester.tap(more);
    await tester.pumpAndSettle();

    expect(timeline, 1);
    expect(
      tester.getSize(find.byType(RequestAttentionCard)).height,
      before,
      reason: 'it leaves for the Timeline instead of expanding in place',
    );
  });

  testWidgets('height ceiling holds at 360 dp and 1.3x text (§9)', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _host(
        RequestAttentionCard(
          beacon: _beacon.copyWith(
            title:
                'Нужен прицеп и пара рук на выходных, иначе всё встанет '
                'совсем — помогите пожалуйста кто может',
            endAt: DateTime.now().add(const Duration(hours: 6)),
          ),
          variant: RequestAttentionCardVariant.pinned,
          facts: const RequestAttentionFacts(
            requestId: 'b1',
            pendingForward: true,
            unclearedOptionalEvents: 3,
          ),
          provenance: _provenance(pinned: _pinnedForward),
          eventTotal: 4,
          eventsPreview: [
            _event(id: 'e1'),
            _event(id: 'e2'),
          ],
          actors: {'u1': _bai, 'u3': _mila},
          onOpenBeacon: () {},
          onOpenTimeline: () {},
          onOfferHelp: () {},
          onForward: () {},
          onFollow: () {},
        ),
        textScaler: 1.3,
        size: const Size(360, 1200),
      ),
    );
    await tester.pumpAndSettle();

    // Positive first: a fixture that rendered nothing would satisfy a ceiling.
    expect(find.byType(RequestAttentionCard), findsOneWidget);
    expect(_insetFor(find.text(_pinnedForward.notePreview)), findsOneWidget);
    expect(find.byKey(RequestAttentionCard.changeLineKey), findsOneWidget);
    expect(find.byKey(RequestAttentionCard.overflowKey), findsOneWidget);
    expect(tester.takeException(), isNull);

    final height = tester.getSize(find.byType(RequestAttentionCard)).height;
    expect(height, lessThanOrEqualTo(kCardCeiling360Scale13));
  });

  testWidgets('the pinned card has no ×; declining is a named ⋮ action', (
    tester,
  ) async {
    var declined = 0;
    await tester.pumpWidget(
      _host(
        _pinnedCard(onCantHelp: () async => declined++, actors: {'u1': _bai}),
      ),
    );
    await tester.pumpAndSettle();

    // Nothing on the pinned card offers the quiet private gesture.
    expect(find.byKey(AttentionMiniCard.dismissKey), findsNothing);
    expect(find.byKey(RequestAttentionCard.clearAllKey), findsNothing);

    await tester.tap(find.byKey(RequestAttentionCard.overflowKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Не могу помочь'));
    await tester.pumpAndSettle();
    expect(declined, 1);
  });

  testWidgets('a post card has no follow action (#247)', (tester) async {
    await tester.pumpWidget(
      _host(
        _pinnedCard(
          actors: {'u1': _bai},
          beacon: _beacon.copyWith(kind: BeaconKind.post),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RequestAttentionCard), findsOneWidget);
    expect(find.byKey(RequestAttentionCard.followKey), findsNothing);
  });

  testWidgets('the pinned card offers help, forward and follow', (
    tester,
  ) async {
    var helped = 0;
    await tester.pumpWidget(
      _host(_pinnedCard(onOfferHelp: () => helped++, actors: {'u1': _bai})),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(RequestAttentionCard.offerHelpKey), findsOneWidget);
    expect(find.byKey(RequestAttentionCard.forwardKey), findsOneWidget);
    expect(find.byKey(RequestAttentionCard.followKey), findsOneWidget);
    // Pinned means no relation yet, so no relation chip (§6.1).
    expect(find.byType(TenturaToneChip), findsNothing);

    await tester.tap(find.byKey(RequestAttentionCard.offerHelpKey));
    await tester.pumpAndSettle();
    expect(helped, 1);
  });

  testWidgets('a grouped card wears its relation and carries no action row', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        RequestAttentionCard(
          beacon: _beacon,
          relation: RequestAttentionRelation.helping,
          facts: const RequestAttentionFacts(
            requestId: 'b1',
            unclearedOptionalEvents: 1,
          ),
          eventTotal: 1,
          eventsPreview: [_event(id: 'e1')],
          actors: {'u3': _mila},
          onOpenBeacon: () {},
          onOpenTimeline: () {},
          onClearEvent: (_) {},
          onClearAll: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // #189: the relation is a word on the sub-line, never a chip.
    expect(find.byType(TenturaToneChip), findsNothing);
    expect(
      find.textContaining('Помогаю · Автор', findRichText: true),
      findsOneWidget,
    );
    expect(find.byKey(RequestAttentionCard.offerHelpKey), findsNothing);
    expect(find.byKey(RequestAttentionCard.followKey), findsNothing);
    // «Разобрано» shows whenever anything is dismissible, one event included.
    expect(find.byKey(RequestAttentionCard.clearAllKey), findsOneWidget);
    expect(find.byKey(RequestAttentionIndicators.dotKey), findsOneWidget);
  });

  testWidgets('Разобрано appears whenever there is an event', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        RequestAttentionCard(
          beacon: _beacon,
          facts: const RequestAttentionFacts(
            requestId: 'b1',
            unclearedOptionalEvents: 2,
          ),
          eventTotal: 2,
          eventsPreview: [
            _event(id: 'e1'),
            _event(id: 'e2'),
          ],
          onOpenBeacon: () {},
          onOpenTimeline: () {},
          onClearEvent: (_) {},
          onClearAll: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(RequestAttentionCard.clearAllKey), findsOneWidget);
  });

  testWidgets('Разобрано disappears when nothing is left to clear', (
    tester,
  ) async {
    var timeline = 0;
    await tester.pumpWidget(
      _host(
        RequestAttentionCard(
          beacon: _beacon,
          relation: RequestAttentionRelation.following,
          facts: const RequestAttentionFacts(requestId: 'b1'),
          onOpenBeacon: () {},
          onOpenTimeline: () => timeline++,
          onClearAll: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(RequestAttentionCard.clearAllKey), findsNothing);
    expect(find.byKey(RequestAttentionIndicators.dotKey), findsNothing);
    // The Timeline is always one tap away, from the footer and from ⋮.
    expect(find.text('Хронология ›'), findsOneWidget);
    expect(find.textContaining('Слежу', findRichText: true), findsOneWidget);

    await tester.tap(find.byKey(RequestAttentionCard.overflowKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Журнал'));
    await tester.pumpAndSettle();
    expect(timeline, 1);
  });

  testWidgets('the header names the Request bare and attributes its author', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        RequestAttentionCard(
          beacon: _beacon,
          facts: const RequestAttentionFacts(requestId: 'b1'),
          onOpenBeacon: () {},
          onOpenTimeline: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Same order as a My Work card: bare title, then who it is from.
    expect(find.text('Наши требования'), findsOneWidget);
    expect(find.textContaining('Автор', findRichText: true), findsWidgets);
    expect(find.textContaining('«'), findsNothing);
    // §6.1: the header carries nothing else — no category, no "updated N ago".
    expect(find.textContaining('обновлен'), findsNothing);
  });

  testWidgets('a user-headlined event is a bare name, a system one a bare '
      'label (§12.10)', (tester) async {
    for (final (kind, expected) in const [
      ('mutualConnectionFormed', 'Автор'),
      ('staleReminder', 'Наши требования'),
    ]) {
      await tester.pumpWidget(
        _host(
          RequestAttentionCard(
            key: ValueKey(kind),
            beacon: _beacon,
            representative: _event(id: 'r', kind: kind),
            facts: const RequestAttentionFacts(requestId: 'b1'),
            onOpenBeacon: () {},
            onOpenTimeline: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(expected), findsWidgets, reason: kind);
      expect(find.text('«Наши требования»'), findsNothing, reason: kind);
    }
  });

  testWidgets('the semantics label is the whole sentence (§11)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        RequestAttentionCard(
          beacon: _beacon,
          relation: RequestAttentionRelation.helping,
          facts: const RequestAttentionFacts(
            requestId: 'b1',
            unclearedOptionalEvents: 2,
          ),
          eventTotal: 2,
          eventsPreview: [
            _event(id: 'e1'),
            _event(id: 'e2'),
          ],
          actors: {'u3': _mila},
          onOpenBeacon: () {},
          onOpenTimeline: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final semantics = tester.getSemantics(
      find.byKey(RequestAttentionCard.semanticsKey),
    );
    expect(semantics.label, contains('Наши требования'));
    expect(semantics.label, contains('Автор'));
    expect(semantics.label, contains('2 новых события'));
    expect(semantics.label, contains('Помогаю'));
  });

  testWidgets('in a list at 360 dp and 2x text, the row below still builds', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      _host(
        SizedBox(
          height: 1600,
          child: ListView(
            children: [
              // The worst case the card can present, not the smallest: long RU
              // title, a deadline, a pinned forward with a note, and events
              // behind it. A minimal fixture passes this test whatever the
              // header does, which is the failure mode the test exists for —
              // U16a's verify pass caught it built that way.
              RequestAttentionCard(
                beacon: _beacon.copyWith(
                  title:
                      'Нужен прицеп и пара рук на выходных, иначе всё встанет '
                      'совсем — помогите пожалуйста кто может',
                  endAt: DateTime.now().add(const Duration(hours: 6)),
                ),
                variant: RequestAttentionCardVariant.pinned,
                facts: const RequestAttentionFacts(
                  requestId: 'b1',
                  pendingForward: true,
                  unclearedOptionalEvents: 3,
                ),
                provenance: _provenance(pinned: _pinnedForward),
                eventTotal: 4,
                eventsPreview: [
                  _event(id: 'e1'),
                  _event(id: 'e2'),
                ],
                actors: {'u1': _bai, 'u3': _mila},
                onOpenBeacon: () {},
                onOpenTimeline: () {},
                onOfferHelp: () {},
                onForward: () {},
                onFollow: () {},
              ),
              const Text('следующая строка', key: ValueKey('next')),
            ],
          ),
        ),
        textScaler: 2,
        size: const Size(360, 1600),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(RequestAttentionCard), findsOneWidget);
    expect(_insetFor(find.text(_pinnedForward.notePreview)), findsOneWidget);
    expect(find.byKey(RequestAttentionCard.changeLineKey), findsOneWidget);
    expect(find.byKey(const ValueKey('next')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('#189 rev 2 — the «вам» zone and one change line', () {
    RequestAttentionCard grouped({
      required List<AttentionReceipt> events,
      int? total,
      InboxProvenance? provenance,
      ValueChanged<String>? onClearEvent,
      VoidCallback? onClearAll,
    }) => RequestAttentionCard(
      beacon: _beacon,
      relation: RequestAttentionRelation.following,
      facts: RequestAttentionFacts(
        requestId: 'b1',
        unclearedOptionalEvents: total ?? events.length,
      ),
      provenance: provenance ?? InboxProvenance.empty,
      eventTotal: total ?? events.length,
      eventsPreview: events,
      actors: {'u1': _bai, 'u2': _gleb, 'u3': _mila, 'u4': _petr},
      onOpenBeacon: () {},
      onOpenTimeline: () {},
      onClearEvent: onClearEvent ?? (_) {},
      onClearAll: onClearAll ?? () {},
    );

    // Built per test, not at declaration: a bundled CI run declares every
    // file's tests up front, and a minute later "40 мин" reads "41 мин".
    late DateTime now;
    late AttentionReceipt olgaOld;
    late AttentionReceipt olgaNew;
    late AttentionReceipt gleb;
    late AttentionReceipt status;
    setUp(() {
      now = DateTime.now().toUtc();
      olgaOld = _event(
        id: 'm1',
        personal: true,
        excerpt: 'Доски привезу к 10',
        createdAt: now.subtract(const Duration(hours: 3)),
      );
      olgaNew = _event(
        id: 'm2',
        personal: true,
        excerpt: 'А ворота кто откроет?',
        createdAt: now.subtract(const Duration(hours: 2)),
      );
      gleb = _event(
        id: 'm3',
        actorUserId: 'u2',
        personal: true,
        excerpt: 'Я с тачкой',
        createdAt: now.subtract(const Duration(hours: 1)),
      );
      status = _event(
        id: 's1',
        kind: 'blockerOpened',
        presentationKey: 'blocker_opened',
        actorUserId: 'u4',
        personal: false,
        excerpt: 'нет ключа от ворот',
        createdAt: now.subtract(const Duration(minutes: 40)),
      );
    });

    testWidgets('on a phone: one sender row, the others named, and the '
        'change line still shows (the old eventCap = 0 bug)', (tester) async {
      await tester.pumpWidget(
        _host(grouped(events: [status, gleb, olgaNew, olgaOld], total: 6)),
      );
      await tester.pumpAndSettle();

      // Newest sender first, in their own words, with a short age.
      expect(find.text('Глеб: Я с тачкой'), findsOneWidget);
      expect(find.text('Мила: А ворота кто откроет?'), findsNothing);
      expect(find.text('↳ ещё вам: Мила'), findsOneWidget);
      expect(find.byKey(RequestAttentionCard.changeLineKey), findsOneWidget);
      expect(find.text('Блокер: нет ключа от ворот'), findsOneWidget);
      expect(find.text('40 мин'), findsOneWidget);
      // Shown: Gleb's one message and the change line; 4 left in the Timeline.
      expect(find.text('Ещё 4 в хронологии ›'), findsOneWidget);
      // E19: @, not the dot, when something is addressed to you.
      expect(
        find.byKey(RequestAttentionCard.forYouIndicatorKey),
        findsOneWidget,
      );
      expect(find.byKey(RequestAttentionIndicators.dotKey), findsNothing);
    });

    testWidgets('a sender row shows their newest message and its × clears '
        'everything they sent', (tester) async {
      final cleared = <String>[];
      await tester.pumpWidget(
        _host(
          grouped(events: [olgaNew, olgaOld], onClearEvent: cleared.add),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Мила: А ворота кто откроет?'), findsOneWidget);
      expect(find.text('Мила: Доски привезу к 10'), findsNothing);
      await tester.tap(find.byKey(AttentionMiniCard.dismissKey));
      await tester.pumpAndSettle();
      expect(cleared, ['m2', 'm1']);
    });

    testWidgets('an author invite and its answers speak in the «вам» zone '
        '(budding)', (tester) async {
      for (final (kind, key, line) in const [
        (
          'authorInviteReceived',
          'author_invite_received',
          'Глеб зовёт вас помочь',
        ),
        (
          'authorInviteAccepted',
          'author_invite_accepted',
          'Глеб принял(а) приглашение',
        ),
        ('authorInviteDeclined', 'author_invite_declined', 'Глеб не сможет'),
      ]) {
        await tester.pumpWidget(
          _host(
            grouped(
              events: [
                _event(
                  id: kind,
                  kind: kind,
                  presentationKey: key,
                  actorUserId: 'u2',
                  personal: true,
                  createdAt: now.subtract(const Duration(hours: 1)),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(line), findsOneWidget, reason: kind);
        expect(
          find.byKey(RequestAttentionCard.forYouIndicatorKey),
          findsOneWidget,
          reason: kind,
        );
        expect(
          find.byKey(RequestAttentionCard.changeLineKey),
          findsNothing,
          reason: kind,
        );
      }
    });

    testWidgets('only general updates: the dot, no «вам» zone', (tester) async {
      await tester.pumpWidget(_host(grouped(events: [status])));
      await tester.pumpAndSettle();

      expect(find.byKey(RequestAttentionCard.forYouZoneKey), findsNothing);
      expect(find.byKey(RequestAttentionCard.forYouIndicatorKey), findsNothing);
      expectDotAfterTitle(
        tester,
        find.byKey(RequestAttentionIndicators.dotKey),
      );
      expect(find.text('Хронология ›'), findsOneWidget);
    });

    testWidgets('a note from the author says «(автор)» and the author leaves '
        'the sub-line', (tester) async {
      await tester.pumpWidget(
        _host(
          grouped(
            events: [status],
            provenance: _provenance(
              pinned: InboxLatestNoteForward(
                forwardId: 'f9',
                senderId: 'a1',
                displayName: 'Автор',
                notePreview: 'Приходи, нужен второй ведущий',
                forwardedAt: now.subtract(const Duration(hours: 1)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Переслано: Автор (автор)'), findsOneWidget);
      final subLine = tester.widget<Text>(
        find.byKey(RequestAttentionCard.subLineKey),
      );
      expect(subLine.textSpan!.toPlainText(), 'Слежу');
      // The note took the only phone slot; the change line is still there.
      expect(find.byKey(RequestAttentionCard.changeLineKey), findsOneWidget);
    });

    testWidgets('notes past the cap fold into «ещё N записок», which opens '
        'all of them', (tester) async {
      await tester.pumpWidget(
        _host(
          grouped(
            events: [status],
            provenance: _provenance(
              senders: const [
                InboxForwardSender(
                  id: 'u2',
                  displayName: 'Глеб',
                  mr: 2,
                  notePreview: 'Могу дать прицеп',
                ),
                InboxForwardSender(
                  id: 'u4',
                  displayName: 'Пётр',
                  mr: 1,
                  notePreview: 'Есть перчатки',
                ),
              ],
              pinned: _pinnedForward,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ещё 2 записки ›'), findsOneWidget);
      await tester.tap(find.byKey(RequestAttentionCard.moreNotesKey));
      await tester.pumpAndSettle();
      final notes = find.byKey(RequestAttentionCard.notesSheetKey);
      expect(notes, findsOneWidget);
      expect(
        ModalRoute.of(tester.element(notes)),
        isA<TenturaModalBottomSheetRoute<void>>(),
      );
      expect(find.text('Есть перчатки'), findsOneWidget);
    });

    testWidgets('Разобрано clears the card and names the count', (
      tester,
    ) async {
      var clearedAll = 0;
      await tester.pumpWidget(
        _host(
          grouped(
            events: [status, gleb],
            total: 2,
            onClearAll: () => clearedAll++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Разобрано'), findsOneWidget);
      await tester.tap(find.byKey(RequestAttentionCard.clearAllKey));
      await tester.pump();
      expect(clearedAll, 1);
      expect(find.text('Убрано 2 события', findRichText: true), findsOneWidget);
    });
  });
}
