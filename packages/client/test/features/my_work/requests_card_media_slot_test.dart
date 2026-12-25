// Requests list cards share one compact leading media slot (a design-system
// token, 56 px) holding a cropped photo or a centred 44 px glyph, 12 px before
// the text. Every text row (eyebrow, title, preview, people) starts at the
// same x, so photo, category and fallback cards line up when they sit next to
// each other, and rows below the overflow menu use the full card width.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_owner_summary.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_child_request_card.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_provenance.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/domain/attention/request_attention_predicate.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';

import '../../support/alignment_expectations.dart';
import '../../support/attachment_photo_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/request_cover_fixture.dart';
import '../../support/requests_media_slot.dart';
import '../../support/typography_expectations.dart';
import 'requests_title_test_support.dart';

const double _tol = .5;

const _helper = Profile(id: 'Uhelper00001', displayName: 'Bob');
const _alice = Profile(id: 'Ualice000001', displayName: 'Alice');
const _viewer = Profile(
  id: requestsTestViewerId,
  displayName: requestsTestViewerName,
);
const _need = 'physical_help';
const _latest = 'Ladders sorted for Saturday?';
const _longTitle =
    'Teen garden food drive fundraiser needs ladders, gloves, wheelbarrows '
    'and a van on Saturday morning near the old market hall';

enum _Media { photo, category, fallback }

class _Spec {
  const _Spec(
    this.id,
    this.title,
    this.media, {
    this.people = false,
    this.author = _viewer,
    this.kind = MyWorkCardKind.authoredActive,
  });

  final String id;
  final String title;
  final _Media media;
  final bool people;
  final Profile author;
  final MyWorkCardKind kind;

  bool get archived => kind == MyWorkCardKind.authoredArchived;
  bool get finished => archived || kind == MyWorkCardKind.authoredFinished;

  _Spec titled(String title) =>
      _Spec(id, title, media, people: people, author: author, kind: kind);
}

const _specs = [
  _Spec('Bphoto000001', 'Photo with people', _Media.photo, people: true),
  _Spec('Bphoto000002', 'Photo alone', _Media.photo),
  _Spec('Bcateg000001', 'Category with people', _Media.category, people: true),
  _Spec('Bcateg000002', 'Category alone', _Media.category),
  _Spec('Bfallb000001', 'Fallback with people', _Media.fallback, people: true),
  _Spec('Bfallb000002', 'Fallback alone', _Media.fallback),
  _Spec(
    'Bhelpo000001',
    'Category from Alice',
    _Media.category,
    author: _alice,
    kind: MyWorkCardKind.helpOfferedActive,
  ),
];

/// A closed Request with neither photo nor category: the neutral glyph.
const _finished = _Spec(
  'Bfinis000001',
  'Finished without a cover',
  _Media.fallback,
  kind: MyWorkCardKind.authoredFinished,
);

/// Requests the viewer archived: one without a cover, one with a photo.
const _archived = [
  _Spec(
    'Barchi000001',
    'Archived without a cover',
    _Media.fallback,
    kind: MyWorkCardKind.authoredArchived,
  ),
  _Spec(
    'Barchi000002',
    'Archived with a photo',
    _Media.photo,
    kind: MyWorkCardKind.authoredArchived,
  ),
];

MyWorkCardViewModel _vm(_Spec spec) {
  final now = DateTime.now();
  final helping = spec.kind == MyWorkCardKind.helpOfferedActive;
  final photo = spec.media == _Media.photo;
  final category = spec.media == _Media.category;
  return MyWorkCardViewModel(
    beaconId: spec.id,
    kind: spec.kind,
    role: helping ? MyWorkCardRole.helpOffered : MyWorkCardRole.authored,
    // The preview line of the card: the room's latest message.
    roomLatestMessageText: _latest,
    roomLatestMessageAuthorId: _helper.id,
    roomLatestMessageAuthorName: _helper.displayName,
    roomLatestMessageAt: now.subtract(const Duration(minutes: 5)),
    roomLastActivityAt: now.subtract(const Duration(minutes: 5)),
    viewerArchived: spec.archived,
    beacon: Beacon.empty.copyWith(
      id: spec.id,
      title: spec.title,
      createdAt: now.subtract(const Duration(hours: 1)),
      updatedAt: now.subtract(const Duration(minutes: 30)),
      author: spec.author,
      status: spec.finished ? BeaconStatus.closed : BeaconStatus.open,
      coverSource: photo ? BeaconCoverSource.photo : BeaconCoverSource.symbol,
      coverImageId: photo ? requestCoverId : null,
      primaryNeedSlug: category ? _need : null,
      needs: category ? {_need} : {},
      admittedHelperUsers: spec.people ? const [_helper] : const [],
      admittedHelperCount: spec.people ? 1 : 0,
    ),
  );
}

MyWorkState _state(List<MyWorkCardViewModel> cards) => MyWorkState(
  firstLoadDone: true,
  archivedDataFetched: true,
  attentionLoaded: true,
  nonArchivedCards: [
    for (final c in cards)
      if (!c.viewerArchived) c,
  ],
  archivedCards: [
    for (final c in cards)
      if (c.viewerArchived) c,
  ],
  filter: cards.every((c) => c.viewerArchived)
      ? MyWorkFilter.archived
      : MyWorkFilter.active,
);

Future<void> _mount(
  WidgetTester tester,
  List<_Spec> specs, {
  Size size = requestsPhone,
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  await cacheRequestCover(requestsTestViewerId);
  await mountRequests(
    tester,
    stubRequestsDesk(_state([for (final s in specs) _vm(s)])),
    size: size,
    locale: locale,
    textScale: textScale,
  );
  await tester.pump();
  expect(find.byType(MyWorkScreen), findsOneWidget);
}

Finder _cardOf(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byType(BeaconCardShell),
);

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder _byId(Finder card, String identifier) => _in(
  card,
  find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.identifier == identifier,
  ),
);

Finder _status(Finder card, String id) =>
    _byId(card, TestIds.myWorkRoomStatus(id));

Finder _preview(Finder card, String id) =>
    _byId(card, TestIds.myWorkLatestMessage(id));

/// Content start of a Requests card: card padding + token slot + 12 px gap.
double _contentStart(BuildContext context) =>
    context.tt.cardPadding.left +
    compactMediaSlotOf(context) +
    context.tt.avatarTextGap;

/// Content end of a card: its right edge minus the 16 px card padding.
double _contentEnd(WidgetTester tester, Finder card) =>
    tester.getRect(card).right - tester.element(card).tt.cardPadding.right;

/// Leading media of [card]: the photo, the category glyph or the neutral glyph.
Rect _media(WidgetTester tester, Finder card, _Media media) {
  final finder = switch (media) {
    _Media.photo => _in(card, find.byType(TenturaPhoto)),
    _Media.category => _in(card, find.byType(TenturaCapabilityGlyph)),
    _Media.fallback => _in(card, find.byType(BeaconIdentityNeutralGlyph)),
  };
  expect(finder, findsOneWidget, reason: '$media media in $card');
  return tester.getRect(finder);
}

/// The slot square: top-start of the identity block, sized by the token.
Rect _slotRect(WidgetTester tester, Finder card) {
  final identity = _in(card, find.byType(BeaconRequestPreviewIdentity));
  final top = tester.getTopLeft(identity);
  final slot = compactMediaSlotOf(tester.element(card));
  return Rect.fromLTWH(top.dx, top.dy, slot, slot);
}

void _expectSlot(WidgetTester tester, Finder card, _Media media) {
  final context = tester.element(card);
  final tt = context.tt;
  expect(
    compactMediaSlotOf(context),
    56,
    reason: 'the compact Requests media slot token is 56 px',
  );
  final cardRect = tester.getRect(card);
  final slot = _slotRect(tester, card);
  expect(
    slot.left - cardRect.left,
    closeTo(tt.cardPadding.left, _tol),
    reason: 'slot starts inside the 16 px card padding',
  );
  final rect = _media(tester, card, media);
  switch (media) {
    case _Media.photo:
      expect(rect.size, slot.size, reason: 'photo fills the whole slot');
      expect(rect.topLeft.dx, closeTo(slot.left, _tol));
      expect(rect.topLeft.dy, closeTo(slot.top, _tol));
      final photo = tester.widget<TenturaPhoto>(
        _in(card, find.byType(TenturaPhoto)),
      );
      expect(photo.fit, BoxFit.cover, reason: 'cropped, never letterboxed');
    case _Media.category:
    case _Media.fallback:
      expect(
        rect.size,
        Size.square(tt.categoryTileSize),
        reason: '$media glyph is the 44 px category tile',
      );
      expect(rect.center.dx, closeTo(slot.center.dx, _tol));
      expect(rect.center.dy, closeTo(slot.center.dy, _tol));
  }
}

void _expectOneContentEdge(WidgetTester tester, _Spec spec) {
  final card = _cardOf(spec.title);
  expect(card, findsOneWidget, reason: spec.title);
  final cardLeft = tester.getTopLeft(card).dx;
  final start = _contentStart(tester.element(card));
  double x(Finder f) => tester.getTopLeft(f).dx - cardLeft;

  final title = _in(card, find.text(spec.title));
  expect(x(title), closeTo(start, _tol), reason: '${spec.title}: title');
  final status = _status(card, spec.id);
  expect(status, findsOneWidget);
  expect(x(status), closeTo(start, _tol), reason: '${spec.title}: eyebrow');
  final preview = _preview(card, spec.id);
  expect(preview, findsOneWidget, reason: '${spec.title}: preview line');
  expect(x(preview), closeTo(start, _tol), reason: '${spec.title}: preview');
  final pile = _in(card, find.byType(BeaconInvolvedPeopleFacePile));
  if (spec.people || spec.author.id != _viewer.id) {
    expect(pile, findsOneWidget, reason: '${spec.title}: people shown');
  }
  final l10n = L10n.of(tester.element(card))!;
  final byline = _in(
    card,
    find.text(l10n.constellationPreviewAuthorLine(spec.author.displayName)),
  );
  // The people row starts with the author name when there is one, else the
  // face pile.
  final firstPeople = byline.evaluate().isNotEmpty ? byline : pile;
  if (firstPeople.evaluate().isNotEmpty) {
    expect(
      x(firstPeople),
      closeTo(start, _tol),
      reason: '${spec.title}: people',
    );
  }
}

/// Only the title's first line is level with the menu glyph and ends before
/// it (#1623); a second line may use the width under it.
void _expectTitleRunsUnder(
  WidgetTester tester,
  Rect menu,
  String title,
  String label,
) {
  final lines = paintedLines(tester, title);
  expect(
    lines.first.right,
    lessThanOrEqualTo(menu.left + _tol),
    reason: '$label: menu over title line 1',
  );
  for (final line in lines.skip(1)) {
    expect(
      line.top,
      greaterThan(menu.center.dy + 12),
      reason: '$label: menu glyph over a later title line',
    );
  }
}

void _expectMenu(WidgetTester tester, _Spec spec) {
  final card = _cardOf(spec.title);
  expect(card, findsOneWidget, reason: spec.title);
  final menu = _in(card, find.byType(BeaconOverflowMenu));
  expect(menu, findsOneWidget);
  final cardRect = tester.getRect(card);
  final end = _contentEnd(tester, card);
  final m = tester.getRect(menu);
  final identity = tester.getRect(
    _in(card, find.byType(BeaconRequestPreviewIdentity)),
  );
  expect(m.width, greaterThanOrEqualTo(kMinInteractiveDimension));
  expect(m.height, greaterThanOrEqualTo(kMinInteractiveDimension));
  expect(m.right, closeTo(end, _tol), reason: 'menu sits at the end');
  expect(m.top, closeTo(identity.top, _tol), reason: 'menu sits at the top');
  _expectTitleRunsUnder(tester, m, spec.title, spec.title);
  final statusRect = tester.getRect(_status(card, spec.id));
  expect(m.overlaps(statusRect), isFalse, reason: 'menu over the eyebrow');
  expect(
    missedTargetEdges(tester, menu),
    isEmpty,
    reason: 'the whole 48 dp target opens the menu',
  );

  // Rows that do not share the menu's height keep the menu's column: they
  // never overlap the menu and still reach the card content end.
  final preview = tester.getRect(_preview(card, spec.id));
  expect(m.overlaps(preview), isFalse, reason: 'menu over the preview');
  expect(
    preview.right,
    closeTo(end, _tol),
    reason: '${spec.title}: preview below the menu uses the full width',
  );
  final pile = _in(card, find.byType(BeaconInvolvedPeopleFacePile));
  if (pile.evaluate().isNotEmpty) {
    final row = find.ancestor(of: pile, matching: find.byType(Row)).first;
    final rowRect = tester.getRect(row);
    expect(m.overlaps(rowRect), isFalse, reason: 'menu over the people row');
    expect(
      rowRect.right,
      closeTo(end, _tol),
      reason: '${spec.title}: people row below the menu uses the full width',
    );
  }
  expect(cardRect.contains(m.center), isTrue);
}

Widget _shellHost(Widget child, {Locale locale = const Locale('en')}) =>
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [child],
          ),
        ),
      ),
    );

BeaconRequestPreviewData _data(_Media media, {String title = _longTitle}) =>
    BeaconRequestPreviewData(
      beaconId: 'Bdirect00001',
      title: title,
      author: _viewer,
      status: BeaconStatus.open,
      phaseStatus: const BeaconPhaseStatusPresentation(
        slot1: 'Looking for helpers',
        slot1Tone: TenturaTone.neutral,
      ),
      coverSource: media == _Media.photo
          ? BeaconCoverSource.photo
          : BeaconCoverSource.symbol,
      coverImageId: media == _Media.photo ? requestCoverId : null,
      primaryNeedSlug: media == _Media.category ? _need : null,
      needs: media == _Media.category ? const {_need} : const {},
    );

void main() {
  setUpRequestsTitleTests();
  setUpAll(loadBundledBodyFont);

  group('Requests list cards share one leading media slot', () {
    // Tall surfaces so the lazy list builds every card; the window class
    // (phone, 375 phone, desktop) follows the width alone.
    for (final size in const [
      Size(390, 3000),
      Size(375, 3000),
      Size(1440, 3000),
    ]) {
      testWidgets(
        'adjacent photo, category and fallback cards line up at '
        '${size.width.toInt()} px wide',
        (tester) async {
          await _mount(tester, _specs, size: size);
          final starts = <double>{};
          for (final spec in _specs) {
            final card = _cardOf(spec.title);
            expect(card, findsOneWidget, reason: spec.title);
            _expectSlot(tester, card, spec.media);
            _expectOneContentEdge(tester, spec);
            starts.add(
              (tester.getTopLeft(_in(card, find.text(spec.title))).dx -
                      tester.getTopLeft(card).dx)
                  .roundToDouble(),
            );
          }
          expect(
            starts,
            hasLength(1),
            reason: 'every card kind starts its text at one x',
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'a finished Request without a cover keeps the slot with a centred '
      'neutral glyph',
      (tester) async {
        await _mount(tester, [_finished, _specs.first]);
        final card = _cardOf(_finished.title);
        expect(card, findsOneWidget);
        _expectSlot(tester, card, _Media.fallback);
        final photoCard = _cardOf(_specs.first.title);
        double titleX(Finder c, String t) =>
            tester.getTopLeft(_in(c, find.text(t))).dx -
            tester.getTopLeft(c).dx;
        expect(
          titleX(card, _finished.title),
          closeTo(titleX(photoCard, _specs.first.title), _tol),
        );
        expect(
          titleX(card, _finished.title),
          closeTo(_contentStart(tester.element(card)), _tol),
        );
      },
    );

    testWidgets(
      'archived Requests keep the slot with a centred neutral glyph, photo '
      'or not, text at one x',
      (tester) async {
        await _mount(tester, _archived);
        for (final spec in _archived) {
          final card = _cardOf(spec.title);
          expect(card, findsOneWidget, reason: spec.title);
          // Finished Requests show the neutral glyph even when they have a photo.
          _expectSlot(tester, card, _Media.fallback);
          expect(
            tester.getTopLeft(_in(card, find.text(spec.title))).dx -
                tester.getTopLeft(card).dx,
            closeTo(_contentStart(tester.element(card)), _tol),
            reason: '${spec.title}: title start',
          );
          expect(
            tester.getTopLeft(_status(card, spec.id)).dx -
                tester.getTopLeft(card).dx,
            closeTo(_contentStart(tester.element(card)), _tol),
            reason: '${spec.title}: eyebrow start',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    for (final size in const [Size(390, 3000), Size(1440, 3000)]) {
      testWidgets(
        'the overflow menu sits top-end with its full target and rows below '
        'it use the full width at ${size.width.toInt()} px',
        (tester) async {
          final specs = [
            for (final s in _specs) s.titled('$_longTitle ${s.id}'),
          ];
          await _mount(tester, specs, size: size);
          for (final spec in specs) {
            _expectMenu(tester, spec);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final surface in const [Size(375, 1600), Size(1280, 1600)]) {
      testWidgets(
        'list keeps 16 px gutters, padding and 12 px between cards at '
        '${surface.width.toInt()} px',
        (tester) async {
          final specs = _specs.take(3).toList();
          await _mount(tester, specs, size: surface);
          final rects = [
            for (final s in specs) tester.getRect(_cardOf(s.title)),
          ]..sort((a, b) => a.top.compareTo(b.top));
          final tt = tester.element(_cardOf(specs.first.title)).tt;
          expect(tt.cardPadding, const EdgeInsets.all(16));
          if (surface.width < 600) {
            for (final rect in rects) {
              expectGutters(Offset.zero & surface, rect, 16);
            }
            for (var i = 1; i < rects.length; i++) {
              expect(rects[i].top - rects[i - 1].bottom, closeTo(12, _tol));
            }
          } else {
            // Desktop: In progress is a grid inside the content column; the
            // cards fill the column and neighbours stay 12 px apart.
            final column = tester.getRect(
              find.descendant(
                of: find.byType(TenturaContentColumn),
                matching: find.byType(CustomScrollView),
              ),
            );
            final left = rects
                .map((r) => r.left)
                .reduce((a, b) => a < b ? a : b);
            final right = rects
                .map((r) => r.right)
                .reduce((a, b) => a > b ? a : b);
            expect(left, closeTo(column.left, _tol));
            expect(right, closeTo(column.right, _tol));
            var neighbours = 0;
            for (final a in rects) {
              for (final b in rects) {
                if ((a.top - b.top).abs() < _tol && b.left > a.right) {
                  neighbours++;
                  expect(
                    b.left - a.right,
                    closeTo(12, _tol),
                    reason: 'row gap',
                  );
                }
                if ((a.left - b.left).abs() < _tol && b.top > a.bottom) {
                  neighbours++;
                  expect(
                    b.top - a.bottom,
                    closeTo(12, _tol),
                    reason: 'column gap',
                  );
                }
              }
            }
            expect(neighbours, greaterThan(0));
          }
          for (final s in specs) {
            final card = _cardOf(s.title);
            final identity = tester.getRect(
              _in(card, find.byType(BeaconRequestPreviewIdentity)),
            );
            final cardRect = tester.getRect(card);
            expect(identity.left - cardRect.left, closeTo(16, _tol));
            expect(identity.top - cardRect.top, closeTo(16, _tol));
            _expectSlot(tester, card, s.media);
          }
        },
      );
    }
  });

  group('Requests card text stays complete on a narrow phone', () {
    for (final (locale, scale) in [
      (const Locale('en'), 1.0),
      (const Locale('en'), 1.3),
      (const Locale('ru'), 1.0),
      (const Locale('ru'), 1.3),
    ]) {
      for (final media in _Media.values) {
        testWidgets(
          '${media.name}: two-line ellipsised title and full status at '
          '375×667 ${locale.languageCode} ×$scale',
          (tester) async {
            await usePhoneSurface(tester);
            final base = _specs.firstWhere((s) => s.media == media);
            final spec = base.titled('$_longTitle ${base.id}');
            // One card per run, so it is the first in the list and on screen.
            await _mount(
              tester,
              [spec],
              size: kPhoneSurface,
              locale: locale,
              textScale: scale,
            );
            final title = find.text(spec.title);
            expect(title, findsOneWidget, reason: 'card is on screen');
            final card = _cardOf(spec.title);
            final paragraph = tester.renderObject<RenderParagraph>(title);
            expect(paragraph.maxLines, 2);
            expect(paragraph.overflow, TextOverflow.ellipsis);
            expect(
              paragraph.didExceedMaxLines,
              isTrue,
              reason: 'the long title is cut with an ellipsis',
            );
            expect(baselines(tester, title), hasLength(2));
            final status = _in(_status(card, spec.id), find.byType(RichText));
            expect(status, findsWidgets);
            for (final line in tester.renderObjectList<RenderParagraph>(
              status,
            )) {
              expect(line.didExceedMaxLines, isFalse, reason: 'full status');
            }
            _expectSlot(tester, card, media);
            expect(
              tester.getTopLeft(title).dx - tester.getTopLeft(card).dx,
              closeTo(_contentStart(tester.element(card)), _tol),
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  // Every My Work card offers at least the forwards graph, so the list never
  // shows a menu-less card; the same Requests header is rendered here in real
  // card shells, side by side, with and without a menu.
  group('adjacent Requests cards with and without a menu', () {
    testWidgets('photo, category and fallback cards share one text edge and '
        'only a card with a menu gives up width for it', (tester) async {
      // Phone width (375), tall enough to lay out all six cards.
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(375, 2400);
      addTearDown(tester.view.reset);
      await cacheRequestCover(requestsTestViewerId);
      final cards = [
        for (final media in _Media.values)
          for (final withMenu in [true, false]) (media, withMenu),
      ];
      String titleOf(_Media media, bool withMenu) =>
          '$_longTitle ${media.name} ${withMenu ? 'menu' : 'plain'}';
      await tester.pumpWidget(
        _shellHost(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              for (final (media, withMenu) in cards)
                BeaconCardShell(
                  onTap: () {},
                  child: BeaconRequestPreviewIdentity(
                    data: _data(media, title: titleOf(media, withMenu)),
                    currentUserId: requestsTestViewerId,
                    statusAsEyebrow: true,
                    trailing: withMenu
                        ? BeaconOverflowMenu(
                            beacon: Beacon.empty.copyWith(
                              id: 'Bdirect00001',
                            ),
                            onForwardsGraph: () {},
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ),
      );
      await tester.pump();
      for (final (media, withMenu) in cards) {
        final label = '${media.name} ${withMenu ? 'with' : 'without'} menu';
        final title = find.text(titleOf(media, withMenu));
        expect(title, findsOneWidget, reason: label);
        final card = find.ancestor(
          of: title,
          matching: find.byType(BeaconCardShell),
        );
        _expectSlot(tester, card, media);
        final cardLeft = tester.getRect(card).left;
        final titleRect = tester.getRect(title);
        expect(
          titleRect.left - cardLeft,
          closeTo(_contentStart(tester.element(card)), _tol),
          reason: '$label: title start',
        );
        final end = _contentEnd(tester, card);
        final menu = _in(card, find.byType(BeaconOverflowMenu));
        if (withMenu) {
          expect(menu, findsOneWidget, reason: label);
          final m = tester.getRect(menu);
          expect(m.right, closeTo(end, _tol), reason: '$label: menu at end');
          _expectTitleRunsUnder(tester, m, titleOf(media, withMenu), label);
        } else {
          expect(menu, findsNothing, reason: label);
          // A wrapped title spans the width it is given, so its rendered
          // right edge is the edge of the space left for it.
          expect(
            titleRect.right,
            closeTo(end, _tol),
            reason: '$label: no menu, so the title reaches the content end',
          );
        }
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('other preview consumers keep their geometry', () {
    testWidgets('a child Request card keeps its header tile size and its '
        'description', (tester) async {
      await tester.pumpWidget(
        _shellHost(
          BeaconChildRequestCard(
            summary: BeaconHierarchySummary(
              beaconId: 'Bchild000001',
              title: 'Child request',
              description: 'Bring two ladders',
              status: BeaconStatus.open,
              publishedAt: DateTime.utc(2026),
              isTombstone: false,
              coverSource: BeaconCoverSource.symbol,
              primaryNeedSlug: _need,
              needs: const {_need},
              owner: const BeaconHierarchyOwnerSummary(
                id: 'Uowner000001',
                displayName: 'Owner',
              ),
            ),
            currentUserId: requestsTestViewerId,
          ),
        ),
      );
      await tester.pump();
      final card = find.byType(BeaconCardShell);
      final tile = _in(card, find.byType(TenturaIdentityTileFrame));
      expect(tile, findsOneWidget);
      expect(
        tester.getSize(tile),
        const Size.square(kBeaconCardHeaderIconSize),
      );
      expect(find.text('Bring two ladders'), findsOneWidget);
      final tt = tester.element(card).tt;
      expect(
        tester.getTopLeft(find.text('Child request')).dx -
            tester.getTopLeft(card).dx,
        closeTo(
          tt.cardPadding.left + kBeaconCardHeaderIconSize + tt.avatarTextGap,
          _tol,
        ),
      );
    });

    testWidgets('the standard preview tokens keep their sizes', (
      tester,
    ) async {
      await tester.pumpWidget(_shellHost(const SizedBox()));
      final tt = tester.element(find.byType(SizedBox).last).tt;
      expect(tt.thumbnailSize, 64);
      expect(tt.categoryTileSize, 44);
    });

    for (final photo in [true, false]) {
      testWidgets(
        'the Inbox forward preview keeps its '
        '${photo ? 'photo thumbnail' : 'category tile'} size',
        (tester) async {
          final image = ImageEntity(
            id: 'preview-photo',
            authorId: _alice.id,
            imageBytes: testAttachmentPhoto().bytes,
            width: 400,
            height: 300,
          );
          final beacon = Beacon.empty.copyWith(
            id: 'Bforwd000001',
            title: 'Forwarded request',
            author: _alice,
            createdAt: DateTime.utc(2026, 6),
            updatedAt: DateTime.utc(2026, 6),
            viewerCanForward: true,
            images: photo ? [image] : const [],
            coverImageId: photo ? image.id : null,
            needs: photo ? const {} : const {_need},
            primaryNeedSlug: photo ? null : _need,
          );
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = requestsPhone;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            _shellHost(
              TenturaResponsiveScope(
                child: RequestAttentionCard(
                  beacon: beacon,
                  variant: RequestAttentionCardVariant.pinned,
                  facts: const RequestAttentionFacts(
                    requestId: 'Bforwd000001',
                    pendingForward: true,
                  ),
                  provenance: const InboxProvenance(
                    senders: [
                      InboxForwardSender(
                        id: 'Uhelper00001',
                        displayName: 'Bob',
                        mr: 1,
                      ),
                    ],
                    totalDistinctSenders: 1,
                    strongestNotePreview: '',
                  ),
                  onOpenBeacon: () {},
                  onOpenTimeline: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final card = find.byType(RequestAttentionCard);
          final tt = tester.element(card).tt;
          final leading = _in(
            card,
            find.byType(photo ? TenturaPhoto : TenturaIdentityTileFrame),
          );
          expect(leading, findsOneWidget);
          expect(
            tester.getSize(leading),
            Size.square(photo ? tt.thumbnailSize : tt.categoryTileSize),
          );
          expect(tester.getSize(leading), Size.square(photo ? 64 : 44));
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
