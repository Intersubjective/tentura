// Request card footers on the Requests list: where the action sits relative
// to the card's identity text and details, how tall and far apart the
// footer pieces are, that a card without an action has no footer band, and
// that an old but still actionable card keeps the normal surface. All
// measurements are structural (getRect), no goldens.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/attention/offer_accepted_dismissals.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/my_work/domain/derive_my_work_cards.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_fetch_types.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_obligation_block.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/offer_accepted_event_subcard.dart';

import '../../support/phone_surface.dart';
import 'my_work_offer_wire_support.dart';
import 'requests_title_test_support.dart';

const _viewer = Profile(
  id: requestsTestViewerId,
  displayName: requestsTestViewerName,
);
const _neighbor = Profile(id: 'Uneighbor0001', displayName: 'Joris');

/// One Request card as the list derives it from fetched rows.
MyWorkCardViewModel _vm(
  String id,
  BeaconStatus status, {
  String? title,
  bool helping = false,
  bool member = false,
  bool accepted = false,
  bool archived = false,
  bool canForward = false,
  CoordinationResponseType? response,
  Duration age = const Duration(minutes: 20),
}) {
  final updatedAt = DateTime.now().subtract(age);
  final admitted = status == BeaconStatus.enoughHelp;
  final beacon = Beacon.empty.copyWith(
    id: id,
    title: title ?? 'Garden project $id',
    author: helping ? _neighbor : _viewer,
    status: status,
    createdAt: updatedAt.subtract(const Duration(days: 3)),
    updatedAt: updatedAt,
    statusChangedAt: updatedAt,
    viewerCanForward: canForward,
    accessLevel: helping
        ? (member ? BeaconAccessLevel.member : BeaconAccessLevel.observer)
        : BeaconAccessLevel.author,
    accessReasons: helping
        // Admitted marks an accepted offer (its own sub-card); a room member
        // without one is a steward.
        ? (accepted
                  ? BeaconAccessReason.admitted
                  : member
                  ? BeaconAccessReason.steward
                  : BeaconAccessReason.applied)
              .bit
        : BeaconAccessReason.author.bit,
    admittedHelperCount: admitted ? 1 : 0,
    admittedHelperUsers: [
      if (admitted && helping) _viewer,
      if (admitted && !helping) _neighbor,
    ],
  );
  final offers = <MyWorkHelpOfferedRow>[
    if (helping)
      (
        beacon: beacon,
        offerHelpMessage: 'I can bring paint',
        helpType: null,
        authorResponseType: response,
        stakeState: CommitmentStakeState.offered,
        forwarderSenders: const <Profile>[],
        helpOfferRowUpdatedAt: updatedAt,
        authorCoordinationUpdatedAt: response == null ? null : updatedAt,
        coordinationAuthor: response == null ? null : _neighbor,
      ),
  ];
  return (archived
          ? buildArchivedViewModels(
              authoredArchived: helping ? [] : [beacon],
              helpOfferedArchived: offers,
            )
          : buildNonArchivedViewModels(
              authoredNonArchived: helping ? [] : [beacon],
              helpOfferedNonArchived: offers,
            ))
      .single;
}

Future<void> _mount(
  WidgetTester tester,
  List<MyWorkCardViewModel> cards, {
  MyWorkFilter filter = MyWorkFilter.active,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  double textScale = 1,
  bool refreshing = false,
  MyWorkState? state,
  List<MyWorkBeaconAttention> attention = const [],
}) async {
  await usePhoneSurface(tester);
  await mountRequests(
    tester,
    stubRequestsDesk(
      state ??
          loadedRequests().copyWith(
            filter: filter,
            refreshingDecisions: refreshing,
            attentionByBeacon: {for (final a in attention) a.beaconId: a},
            nonArchivedCards: [
              for (final c in cards)
                if (!c.viewerArchived) c,
            ],
            archivedCards: [
              for (final c in cards)
                if (c.viewerArchived) c,
            ],
            archivedCountHint: cards.where((c) => c.viewerArchived).length,
          ),
    ),
    size: kPhoneSurface,
    locale: locale,
    brightness: brightness,
    textScale: textScale,
  );
}

Finder _card(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byType(BeaconCardShell),
);

/// The footer slot the card passes to its shell, or null when it has none.
Finder? _footer(WidgetTester tester, Finder card) {
  final footer = tester.widget<BeaconCardShell>(card).footer;
  return footer == null ? null : find.byWidget(footer);
}

/// A visible button in [card] (not the overflow menu) labelled [label].
Finder _button(Finder card, String label) => find.ancestor(
  of: descendantOf(card, find.text(label)),
  matching: find.byElementPredicate(
    (e) =>
        e.widget is ButtonStyleButton &&
        e.findAncestorWidgetOfExactType<BeaconOverflowMenu>() == null,
  ),
);

/// The button's painted surface (its tap target may be larger).
Rect _visual(WidgetTester tester, Finder button) =>
    tester.getRect(descendantOf(button, find.byType(Material)).first);

/// Where the button's first painted glyph (icon or label) starts.
double _paintedStart(WidgetTester tester, Finder button) {
  final parts = [
    ...descendantOf(button, find.byType(RichText)).evaluate(),
    ...descendantOf(button, find.byType(Icon)).evaluate(),
  ];
  expect(parts, isNotEmpty);
  return parts
      .map((e) => (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx)
      .reduce((a, b) => a < b ? a : b);
}

/// The identity text edge: where the Request title starts.
double _titleStart(WidgetTester tester, Finder card, String title) =>
    tester.getTopLeft(descendantOf(card, find.text(title))).dx;

Color? _surface(WidgetTester tester, Finder card) {
  final tech = descendantOf(card, find.byType(TenturaTechCard)).first;
  return tester
      .widget<Material>(descendantOf(tech, find.byType(Material)).first)
      .color;
}

void _expectFooterMetrics(WidgetTester tester, Finder card, Finder button) {
  final body = tester.getRect(
    find.byWidget(tester.widget<BeaconCardShell>(card).child),
  );
  final footer = tester.getRect(_footer(tester, card)!);
  final visual = _visual(tester, button);
  expect(
    footer.top - body.bottom,
    inInclusiveRange(12, 16),
    reason: 'Body to footer is one 12–16 px section gap',
  );
  expect(visual.height, closeTo(40, .5), reason: 'Visual button is 40 px');
  final target = tester.getSize(button);
  expect(target.height, greaterThanOrEqualTo(kMinInteractiveDimension));
  expect(target.width, greaterThanOrEqualTo(kMinInteractiveDimension));
  final inner = requestCardInset(tester, card);
  expect(
    tester.getRect(card).bottom - visual.bottom,
    lessThanOrEqualTo(inner.top - tester.getRect(card).top + 4 + .5),
    reason: 'No empty band under the footer action',
  );
}

/// Card bottom minus body bottom for a [BeaconCardShell] built with the
/// same theme and no footer: the only band a footer-less card may have.
Future<double> _bareShellBottomGap(WidgetTester tester) async {
  const body = Key('bare-shell-body');
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: const Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: BeaconCardShell(
            bodyMinHeight: 0,
            child: SizedBox(key: body, height: 48),
          ),
        ),
      ),
    ),
  );
  final shell = find.byType(BeaconCardShell);
  return tester.getRect(shell).bottom - tester.getRect(find.byKey(body)).bottom;
}

/// The text runs of [card]'s body other than its title: its metadata.
List<Rect> _metadataRects(WidgetTester tester, Finder card, String title) {
  final body = find.byWidget(tester.widget<BeaconCardShell>(card).child);
  return [
    for (final e in descendantOf(body, find.byType(RichText)).evaluate())
      if ((e.widget as RichText).text.toPlainText().trim().isNotEmpty &&
          (e.widget as RichText).text.toPlainText() != title)
        tester.getRect(find.byElementPredicate((x) => x == e)),
  ];
}

const _obligationTitle = 'Confirm the pickup time';

/// A live obligation on [beaconId]: rendered as rows in the card's footer.
MyWorkBeaconAttention _needsMe(String beaconId) => MyWorkBeaconAttention(
  beaconId: beaconId,
  unseenCount: 0,
  liveObligations: [
    AttentionReceipt(
      id: '$beaconId-needs-me',
      category: 'asksOfMe',
      kind: 'needsMe',
      priority: 'normal',
      title: _obligationTitle,
      body: 'Please confirm',
      actionUrl: '/#/',
      createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
      collapsedCount: 1,
      presentationPayloadJson: '{}',
      surface: AttentionSurface.myWork,
      beaconId: beaconId,
      requiresAction: true,
    ),
  ],
);

/// An uncleared room update on [beaconId]: one optional row in the footer.
MyWorkBeaconAttention _roomUpdate(String beaconId) => MyWorkBeaconAttention(
  beaconId: beaconId,
  unseenCount: 1,
  latestUnseen: AttentionReceipt(
    id: '$beaconId-update',
    category: 'coordination',
    kind: 'roomMessagePosted',
    priority: 'normal',
    title: 'Update',
    body: 'Something happened',
    actionUrl: '/#/',
    createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
    collapsedCount: 1,
    presentationKey: 'room_message_posted',
    presentationPayloadJson: '{}',
    surface: AttentionSurface.myWork,
    beaconId: beaconId,
  ),
);

class _NoDismissals implements OfferAcceptedDismissalPort {
  @override
  Future<Set<String>> load({required String viewerId}) async => {};

  @override
  Future<Set<String>> dismiss({
    required String viewerId,
    required String beaconId,
  }) async => {};
}

void main() {
  setUpRequestsTitleTests();
  setUp(() {
    GetIt.I.registerSingleton<OfferAcceptedDismissals>(
      OfferAcceptedDismissals(_NoDismissals()),
    );
  });

  group('Forward floats at the bottom end of the card', () {
    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets('${locale.languageCode} 375×667', (tester) async {
        const title = 'Help me find initial audience';
        await _mount(tester, [
          _vm('seek', BeaconStatus.open, title: title, canForward: true),
        ], locale: locale);
        final l10n = lookupL10n(locale);
        final card = _card(title);
        final forward = _button(card, l10n.labelForward);
        expect(forward, findsOneWidget);
        final inner = requestCardInset(tester, card);
        final visual = _visual(tester, forward);
        final body = tester.getRect(
          find.byWidget(tester.widget<BeaconCardShell>(card).child),
        );
        expect(visual.right, closeTo(inner.right, .5));
        expect(visual.top, greaterThan(body.bottom));
        _expectFooterMetrics(tester, card, forward);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('A single simple action starts at the identity text edge', () {
    testWidgets(
      'author Open discussion from the wire, EN 375×667',
      (tester) async {
        await usePhoneSurface(tester);
        final server = DeskOfferWireServer()
          ..status = BeaconStatus.enoughHelp
          ..offers = [
            const DeskWireOffer(
              firstDeskHelper,
              firstDeskQuote,
              resolved: true,
              admitted: true,
              receiptCount: 0,
            ),
          ];
        await withOfferDesk(
          tester,
          server,
          (_, _, _, _) async {
            final card = _card(offerDeskTitle);
            expect(card, findsOneWidget);
            final action = _button(card, 'Open discussion');
            expect(action, findsOneWidget);
            expect(
              _paintedStart(tester, action),
              closeTo(_titleStart(tester, card, offerDeskTitle), .5),
              reason: 'Open discussion starts where the title text starts',
            );
            _expectFooterMetrics(tester, card, action);
            expect(tester.takeException(), isNull);
          },
          size: kPhoneSurface,
        );
      },
    );

    testWidgets('helper View offer from the wire, EN 375×667', (tester) async {
      await usePhoneSurface(tester);
      final server = DeskOfferWireServer()
        ..viewerIsAuthor = false
        ..viewerOfferedHelp = true
        ..offers = [
          const DeskWireOffer(offerDeskAuthor, firstDeskQuote, receiptCount: 0),
        ];
      await withOfferDesk(
        tester,
        server,
        (_, _, _, _) async {
          final card = _card(offerDeskTitle);
          expect(card, findsOneWidget);
          final action = _button(card, 'View offer');
          expect(action, findsOneWidget);
          expect(
            _paintedStart(tester, action),
            closeTo(_titleStart(tester, card, offerDeskTitle), .5),
          );
          expect(tester.takeException(), isNull);
        },
        size: kPhoneSurface,
      );
    });

    testWidgets('an action too long for the title edge takes the full width, '
        'helper Open discussion (member), RU 375×667 at 1.3×', (
      tester,
    ) async {
      const title = 'Челлендж: стартап за 15 минут';
      await _mount(
        tester,
        [
          _vm(
            'help',
            BeaconStatus.open,
            title: title,
            helping: true,
            member: true,
          ),
        ],
        locale: const Locale('ru'),
        textScale: 1.3,
      );
      final card = _card(title);
      final action = _button(card, 'Открыть обсуждение');
      expect(action, findsOneWidget);
      final inner = requestCardInset(tester, card);
      final room = inner.right - _titleStart(tester, card, title);
      final label = descendantOf(action, find.text('Открыть обсуждение'));
      expect(
        tester
            .renderObject<RenderParagraph>(label)
            .getMaxIntrinsicWidth(
              double.infinity,
            ),
        greaterThan(room),
        reason: 'The label is wider than the room right of the title edge',
      );
      expect(
        _paintedStart(tester, action),
        closeTo(inner.left, .5),
        reason: 'A long action starts at the card content edge',
      );
      expect(
        _visual(tester, action).right,
        lessThanOrEqualTo(inner.right + .5),
      );
      expect(
        tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'after a full-width accepted-offer section the action starts at that section edge',
    (tester) async {
      const title = 'Moving day Saturday';
      await _mount(tester, [
        _vm(
          'accepted',
          BeaconStatus.open,
          title: title,
          helping: true,
          member: true,
          accepted: true,
          response: CoordinationResponseType.useful,
        ),
      ]);
      await tester.pump(const Duration(seconds: 1));
      final card = _card(title);
      final section = descendantOf(
        card,
        find.byType(OfferAcceptedEventSubcard),
      );
      expect(section, findsOneWidget);
      final action = _button(card, 'Open discussion');
      expect(action, findsOneWidget);
      final sectionRect = tester.getRect(section);
      expect(_visual(tester, action).top, greaterThan(sectionRect.bottom));
      expect(
        _paintedStart(tester, action),
        closeTo(sectionRect.left, .5),
        reason: 'The action follows the details section, not the title edge',
      );
      expect(
        _visual(tester, action).top - sectionRect.bottom,
        inInclusiveRange(12, 16),
        reason: 'Footer sections are one 12–16 px gap apart',
      );
      _expectFooterMetrics(tester, card, action);
    },
  );

  for (final locale in [const Locale('en'), const Locale('ru')]) {
    testWidgets(
      'after full-width obligation rows the action starts at their edge, '
      '${locale.languageCode} 375×667',
      (tester) async {
        const title = 'Paint the fence';
        final vm = _vm(
          'owed',
          BeaconStatus.open,
          title: title,
          helping: true,
          member: true,
        );
        await _mount(
          tester,
          [vm],
          locale: locale,
          attention: [_needsMe(vm.beaconId)],
        );
        final l10n = lookupL10n(locale);
        final card = _card(title);
        final section = descendantOf(card, find.byType(MyWorkObligationBlock));
        expect(section, findsOneWidget);
        expect(
          descendantOf(section, find.text(_obligationTitle)),
          findsWidgets,
          reason: 'The obligation renders as its own full-width rows',
        );
        final sectionRect = tester.getRect(section);
        final action = _button(card, l10n.myWorkOpenChat);
        expect(action, findsOneWidget);
        final visual = _visual(tester, action);
        expect(visual.top, greaterThan(sectionRect.bottom));
        expect(
          sectionRect.left,
          lessThan(_titleStart(tester, card, title) - 1),
          reason: 'The rows are wider than the identity text column',
        );
        expect(
          _paintedStart(tester, action),
          closeTo(sectionRect.left, .5),
          reason: 'The action follows the obligation rows, not the title edge',
        );
        expect(
          visual.top - sectionRect.bottom,
          inInclusiveRange(12, 16),
          reason: 'Obligation rows and the action are one 12–16 px gap apart',
        );
        _expectFooterMetrics(tester, card, action);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'Forward is the last footer piece, under an update row, at the bottom end',
    (tester) async {
      const title = 'Help me find initial audience';
      final vm = _vm('seek', BeaconStatus.open, title: title, canForward: true);
      await _mount(tester, [vm], attention: [_roomUpdate(vm.beaconId)]);
      final card = _card(title);
      final section = descendantOf(card, find.byType(MyWorkObligationBlock));
      expect(
        section,
        findsOneWidget,
        reason: 'The update row is in the footer',
      );
      final forward = _button(card, 'Forward');
      expect(forward, findsOneWidget);
      final footer = tester.getRect(_footer(tester, card)!);
      final target = tester.getRect(forward);
      final visual = _visual(tester, forward);
      final inner = requestCardInset(tester, card);
      expect(visual.top, greaterThan(tester.getRect(section).bottom));
      expect(visual.right, closeTo(inner.right, .5));
      expect(
        target.bottom,
        closeTo(footer.bottom, .5),
        reason: 'Nothing follows Forward in the footer',
      );
      expect(
        visual.top - tester.getRect(section).bottom,
        inInclusiveRange(12, 16),
        reason: 'The update row and Forward are one 12–16 px gap apart',
      );
      _expectFooterMetrics(tester, card, forward);
      expect(tester.takeException(), isNull);
    },
  );

  group('Several actions use the full width and wrap', () {
    for (final scale in [1.0, 1.3]) {
      testWidgets('draft Edit + Send, RU 375×667 at $scale×', (tester) async {
        const title = 'Черновик';
        await _mount(
          tester,
          [_vm('draft', BeaconStatus.draft, title: title)],
          filter: MyWorkFilter.drafts,
          locale: const Locale('ru'),
          textScale: scale,
        );
        final card = _card(title);
        final edit = _button(card, 'Редактировать черновик');
        final send = _button(card, 'Отправить');
        expect(edit, findsOneWidget);
        expect(send, findsOneWidget);
        final inner = requestCardInset(tester, card);
        for (final button in [edit, send]) {
          final r = _visual(tester, button);
          expect(r.left, greaterThanOrEqualTo(inner.left - .5));
          expect(r.right, lessThanOrEqualTo(inner.right + .5));
          for (final p in tester.renderObjectList<RenderParagraph>(
            descendantOf(button, find.byType(RichText)),
          )) {
            expect(p.didExceedMaxLines, isFalse, reason: 'Full label');
          }
        }
        // The group starts at the leading edge and runs over the full width,
        // rather than huddling against the end.
        final first = [
          edit,
          send,
        ].map((b) => _visual(tester, b).left).reduce((a, b) => a < b ? a : b);
        expect(first, lessThanOrEqualTo(_titleStart(tester, card, title) + .5));
        expect(first, greaterThanOrEqualTo(inner.left - .5));
        if (scale > 1) {
          // Both full labels do not fit one 327 px run at 1.3×: the second
          // action wraps onto its own run below the first.
          final a = _visual(tester, edit);
          final b = _visual(tester, send);
          final upper = a.top <= b.top ? a : b;
          final lower = a.top <= b.top ? b : a;
          expect(
            lower.top,
            greaterThanOrEqualTo(upper.bottom),
            reason: 'Edit and Send sit on two runs',
          );
          expect(lower.left, closeTo(first, .5), reason: 'Runs share a start');
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('A card without an action has no footer', () {
    for (final (name, vm) in [
      ('finished authored', _vm('done', BeaconStatus.closed, title: 'Done')),
      (
        'finished helper',
        _vm('helped', BeaconStatus.closed, title: 'Helped', helping: true),
      ),
    ]) {
      testWidgets(name, (tester) async {
        await _mount(tester, [vm], filter: MyWorkFilter.all);
        final card = _card(vm.beacon.title);
        expect(card, findsOneWidget);
        expect(_footer(tester, card), isNull);
        final body = tester.getRect(
          find.byWidget(tester.widget<BeaconCardShell>(card).child),
        );
        final gap = tester.getRect(card).bottom - body.bottom;
        final bare = await _bareShellBottomGap(tester);
        expect(
          gap,
          closeTo(bare, .5),
          reason: 'Same bottom band as a shell built without a footer',
        );
      });
    }
  });

  group('A stale actionable card looks enabled', () {
    for (final brightness in Brightness.values) {
      testWidgets('${brightness.name} theme', (tester) async {
        const fresh = 'Fresh arranged request';
        const stale = 'Stale arranged request';
        await _mount(tester, [
          _vm('fresh', BeaconStatus.enoughHelp, title: fresh),
          _vm(
            'stale',
            BeaconStatus.enoughHelp,
            title: stale,
            age: const Duration(days: 30),
          ),
        ], brightness: brightness);
        final active = _card(fresh);
        final old = _card(stale);
        final tt = tester.element(old).tt;
        expect(_surface(tester, old), _surface(tester, active));
        expect(_surface(tester, old), tt.card);
        final action = _button(old, 'Open discussion');
        expect(action, findsOneWidget);
        expect(tester.widget<ButtonStyleButton>(action).enabled, isTrue);
        final l10n = lookupL10n(const Locale('en'));
        final quiet = {
          for (var d = 28; d <= 31; d++) l10n.beaconPhaseQuietForDays(d),
        };
        final ages = <Color?>[
          for (final p in tester.renderObjectList<RenderParagraph>(
            descendantOf(old, find.byType(RichText)),
          ))
            if (quiet.any(
              (q) => p.text.toPlainText().toLowerCase().contains(
                q.toLowerCase(),
              ),
            ))
              p.text.style?.color ??
                  (p.text as TextSpan).children
                      ?.whereType<TextSpan>()
                      .firstWhere(
                        (c) => quiet.any(
                          (q) => (c.text ?? '').toLowerCase().contains(
                            q.toLowerCase(),
                          ),
                        ),
                      )
                      .style
                      ?.color,
        ];
        expect(ages, isNotEmpty, reason: 'The card shows its quiet age');
        expect(ages, everyElement(tt.textMuted), reason: 'Age is muted only');
      });
    }

    testWidgets('a month-old arranged Request from the wire, EN 375×667', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final server = DeskOfferWireServer()
        ..status = BeaconStatus.enoughHelp
        ..updatedAt = DateTime.now()
            .toUtc()
            .subtract(const Duration(days: 30))
            .toIso8601String()
        ..offers = [
          const DeskWireOffer(
            firstDeskHelper,
            firstDeskQuote,
            resolved: true,
            admitted: true,
            receiptCount: 0,
          ),
        ];
      await withOfferDesk(
        tester,
        server,
        (_, _, _, _) async {
          final card = _card(offerDeskTitle);
          expect(card, findsOneWidget);
          final tt = tester.element(card).tt;
          expect(_surface(tester, card), tt.card, reason: 'Normal surface');
          final action = _button(card, 'Open discussion');
          expect(action, findsOneWidget);
          expect(tester.widget<ButtonStyleButton>(action).enabled, isTrue);
          expect(
            _paintedStart(tester, action),
            closeTo(_titleStart(tester, card, offerDeskTitle), .5),
            reason: 'The old card lays its action out like an active one',
          );
          expect(tester.takeException(), isNull);
        },
        size: kPhoneSurface,
      );
    });
  });

  group('Reference cards together on a 375×667 RU phone', () {
    for (final scale in [1.0, 1.3]) {
      testWidgets('Forward, Open discussion and draft at $scale×', (
        tester,
      ) async {
        const forwardTitle = 'Помогите найти первую аудиторию';
        const helpTitle = 'Челлендж: стартап за 15 минут';
        const draftTitle = 'Черновик встречи';
        final l10n = lookupL10n(const Locale('ru'));
        await _mount(
          tester,
          [
            _vm(
              'seek',
              BeaconStatus.open,
              title: forwardTitle,
              canForward: true,
            ),
            _vm(
              'help',
              BeaconStatus.open,
              title: helpTitle,
              helping: true,
              member: true,
            ),
            _vm('draft', BeaconStatus.draft, title: draftTitle),
          ],
          filter: MyWorkFilter.all,
          locale: const Locale('ru'),
          textScale: scale,
        );
        final titleStarts = <double>[];
        for (final (title, labels) in [
          // List order (top to bottom), so each reveal scrolls downward.
          (helpTitle, [l10n.myWorkOpenChat]),
          (forwardTitle, [l10n.labelForward]),
          (draftTitle, [l10n.editDraftTitle, 'Отправить']),
        ]) {
          await tester.scrollUntilVisible(
            find.text(title),
            120,
            scrollable: find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          final card = _card(title);
          await tester.ensureVisible(card);
          await tester.pumpAndSettle();
          expect(card, findsOneWidget, reason: title);
          titleStarts.add(_titleStart(tester, card, title));
          final cardRect = tester.getRect(card);
          final inner = requestCardInset(tester, card);
          final titleRect = tester.getRect(
            descendantOf(card, find.text(title)),
          );
          final actions = [for (final l in labels) _button(card, l)];
          var firstActionTop = double.infinity;
          for (final (i, action) in actions.indexed) {
            expect(action, findsOneWidget, reason: '$title: ${labels[i]}');
            final r = _visual(tester, action);
            firstActionTop = r.top < firstActionTop ? r.top : firstActionTop;
            expect(
              r.left >= inner.left - .5 && r.right <= inner.right + .5,
              isTrue,
              reason: '$title: ${labels[i]} is not clipped ($r in $inner)',
            );
            expect(r.bottom, lessThanOrEqualTo(cardRect.bottom));
            for (final p in tester.renderObjectList<RenderParagraph>(
              descendantOf(action, find.byType(RichText)),
            )) {
              expect(p.didExceedMaxLines, isFalse, reason: 'Full label');
            }
          }
          // Metadata is grouped with the title: every body text line sits in
          // the identity block above the actions, and the block ends one
          // 12–16 px section gap above the first action.
          expect(
            titleRect.bottom,
            lessThanOrEqualTo(firstActionTop - 12 + .5),
            reason: '$title: the title stays above the footer',
          );
          final meta = _metadataRects(tester, card, title);
          expect(meta, isNotEmpty, reason: '$title has metadata');
          for (final m in meta) {
            expect(m.top, greaterThanOrEqualTo(cardRect.top));
            expect(
              m.bottom,
              lessThanOrEqualTo(firstActionTop - 12 + .5),
              reason: '$title: metadata stays in the identity block',
            );
          }
          final lastMeta = meta
              .map((m) => m.bottom)
              .reduce((a, b) => a > b ? a : b);
          expect(
            firstActionTop - lastMeta,
            inInclusiveRange(12, 16),
            reason: '$title: metadata to action is one section gap',
          );
        }
        expect(
          titleStarts.every((x) => (x - titleStarts.first).abs() <= .5),
          isTrue,
          reason: 'All three titles share one axis: $titleStarts',
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
