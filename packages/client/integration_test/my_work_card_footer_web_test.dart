// In the browser, a Request card's overflow menu and every footer action
// answer mouse, touch and keyboard with at least a 48 px target, and a single
// footer action starts at the card's identity text edge. Only navigation
// intents are recorded: Forward and Send are hovered and focused, never
// activated, so nothing is forwarded and no invitation is sent.
//
// Run: ./scripts/run_client_integration_web_local.sh \
//   integration_test/my_work_card_footer_web_test.dart
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/my_work/domain/derive_my_work_cards.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_filter.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_request_preview_identity.dart';

import '../test/features/my_work/requests_preview_identity_wire_test.dart'
    show withOfferedRequest;
import '../test/features/my_work/requests_title_test_support.dart';
import '../test/support/fake_app_navigator.dart';

Finder _in(Finder card, Finder child) =>
    find.descendant(of: card, matching: child);

Finder _cardOf(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byType(BeaconCardShell),
);

/// A visible footer button in [card] (not inside the overflow menu).
Finder _button(Finder card, String label) => find.ancestor(
  of: _in(card, find.text(label)),
  matching: find.byElementPredicate(
    (e) =>
        e.widget is ButtonStyleButton &&
        e.findAncestorWidgetOfExactType<BeaconOverflowMenu>() == null,
  ),
);

double _titleStart(WidgetTester tester, Finder card) {
  final identity = _in(card, find.byType(BeaconRequestPreviewIdentity));
  final title = tester
      .widget<BeaconRequestPreviewIdentity>(identity)
      .data
      .title;
  return tester.getTopLeft(_in(identity, find.text(title))).dx;
}

double _paintedStart(WidgetTester tester, Finder button) =>
    [
          ..._in(button, find.byType(RichText)).evaluate(),
          ..._in(button, find.byType(Icon)).evaluate(),
        ]
        .map(
          (e) => (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dx,
        )
        .reduce((a, b) => a < b ? a : b);

/// The open popup: any overflow menu lists its entries as menu items.
Finder get _openMenuItems => find.byWidgetPredicate(
  (w) => w is PopupMenuEntry && w is! PopupMenuDivider,
);

bool _focusInside(Finder scope) {
  final primary = FocusManager.instance.primaryFocus?.context;
  if (primary == null) return false;
  return find
      .descendant(
        of: scope,
        matching: find.byElementPredicate((e) => e == primary),
        matchRoot: true,
      )
      .evaluate()
      .isNotEmpty;
}

/// Tabs forward until focus lands inside [target]; fails after [limit] tabs.
Future<void> _tabTo(
  WidgetTester tester,
  Finder target,
  String what, {
  int limit = 30,
}) async {
  for (var i = 0; i < limit; i++) {
    if (_focusInside(target)) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
  }
  expect(_focusInside(target), isTrue, reason: 'Tab reaches $what');
}

/// [target] is at least 48×48 and a mouse hovering its centre lands on it.
Future<void> _expectMouseTarget(
  WidgetTester tester,
  Finder target,
  String what,
) async {
  final size = tester.getSize(target);
  expect(
    size.height,
    greaterThanOrEqualTo(kMinInteractiveDimension),
    reason: '$what target height',
  );
  expect(
    size.width,
    greaterThanOrEqualTo(kMinInteractiveDimension),
    reason: '$what target width',
  );
  expect(
    target.hitTestable(),
    findsOneWidget,
    reason: '$what receives the pointer at its centre',
  );
  final mouse = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    pointer: 1,
  );
  await mouse.addPointer(location: tester.getCenter(target));
  await tester.pumpAndSettle();
  final hit = tester.hitTestOnBinding(tester.getCenter(target));
  final box = tester.renderObject(target);
  expect(
    hit.path.any(
      (entry) =>
          entry.target is RenderObject &&
          (identical(entry.target, box) ||
              _isDescendant(entry.target as RenderObject, box)),
    ),
    isTrue,
    reason: 'A hovering mouse at the centre of $what lands on it',
  );
  await mouse.removePointer();
  await tester.pumpAndSettle();
}

/// A mouse click on [target] whose pointer leaves again, so later hover
/// checks can add their own mouse.
Future<void> _mouseClick(WidgetTester tester, Finder target) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: tester.getCenter(target));
  await mouse.down(tester.getCenter(target));
  await mouse.up();
  await mouse.removePointer();
}

bool _isDescendant(RenderObject node, RenderObject ancestor) {
  for (var n = node.parent; n != null; n = n.parent) {
    if (identical(n, ancestor)) return true;
  }
  return false;
}

Future<void> _expectMenuOpensAndCloses(
  WidgetTester tester,
  Finder card,
  Future<void> Function(Finder menu) open,
  String how,
) async {
  final menu = _in(card, find.byType(BeaconOverflowMenu));
  expect(menu, findsOneWidget);
  expect(_openMenuItems, findsNothing);
  await open(menu);
  await tester.pumpAndSettle();
  expect(_openMenuItems, findsWidgets, reason: '$how opens the menu');
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  expect(_openMenuItems, findsNothing, reason: 'Escape closes the menu');
}

void _expectOpenedPeople(FakeAppNavigator navigator, String id) {
  final opens = navigator.named('openBeacon');
  expect(navigator.intents, hasLength(1));
  expect(opens.single.args['id'], id);
  expect(opens.single.args['viewTab'], kBeaconViewTabPeople);
  expect(navigator.named('forwardBeacon'), isEmpty);
  navigator.intents.clear();
}

const _viewer = Profile(
  id: requestsTestViewerId,
  displayName: requestsTestViewerName,
);
const _neighbor = Profile(id: 'Uneighbor0001', displayName: 'Joris');

Beacon _beacon(String id, String title, BeaconStatus status) {
  final at = DateTime.now().subtract(const Duration(minutes: 20));
  return Beacon.empty.copyWith(
    id: id,
    title: title,
    author: _viewer,
    status: status,
    createdAt: at.subtract(const Duration(days: 3)),
    updatedAt: at,
    statusChangedAt: at,
    viewerCanForward: status == BeaconStatus.open,
    accessLevel: BeaconAccessLevel.author,
    accessReasons: BeaconAccessReason.author.bit,
    admittedHelperCount: status == BeaconStatus.enoughHelp ? 1 : 0,
    admittedHelperUsers: [if (status == BeaconStatus.enoughHelp) _neighbor],
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpRequestsTitleTests();

  testWidgets(
    'the card menu opens with mouse, touch and keyboard, and View offer '
    'answers all three from the identity text edge',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      await withOfferedRequest(tester, (card, id) async {
        final l10n = L10n.of(tester.element(card))!;
        final offer = _button(card, l10n.myWorkViewOffer);
        expect(offer, findsOneWidget);
        final menu = _in(card, find.byType(BeaconOverflowMenu));
        await _expectMouseTarget(tester, offer, 'View offer');
        await _expectMouseTarget(tester, menu, 'the overflow menu');

        // Mouse.
        await _expectMenuOpensAndCloses(tester, card, (menu) async {
          await tester.tap(menu, kind: PointerDeviceKind.mouse);
        }, 'A mouse click');
        await tester.tap(offer, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        _expectOpenedPeople(navigator, id);

        // Touch.
        await _expectMenuOpensAndCloses(tester, card, (menu) async {
          await tester.tap(menu);
        }, 'A touch tap');
        await tester.tap(offer);
        await tester.pumpAndSettle();
        _expectOpenedPeople(navigator, id);

        // Keyboard: Tab reaches the menu button and Enter opens the menu,
        // then Tab reaches the footer action and Enter activates it.
        await _expectMenuOpensAndCloses(tester, card, (menu) async {
          await _tabTo(tester, menu, 'the overflow menu');
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        }, 'Tab + Enter');
        await _tabTo(tester, offer, 'View offer');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        _expectOpenedPeople(navigator, id);

        expect(
          _paintedStart(tester, offer),
          closeTo(_titleStart(tester, card), .5),
          reason: 'The footer action starts at the identity text edge',
        );
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'every footer action is a hoverable, focusable 48 px target and the '
    'single Open discussion action starts at the identity text edge',
    (tester) async {
      final navigator = registerFakeAppNavigator();
      const seek = 'Help me find initial audience';
      const arranged = 'Moving day Saturday';
      const draft = 'Garden meetup draft';
      final cards = buildNonArchivedViewModels(
        authoredNonArchived: [
          _beacon('seek', seek, BeaconStatus.open),
          _beacon('arranged', arranged, BeaconStatus.enoughHelp),
          _beacon('draft', draft, BeaconStatus.draft),
        ],
        helpOfferedNonArchived: const [],
      );
      await mountRequests(
        tester,
        stubRequestsDesk(
          loadedRequests().copyWith(
            filter: MyWorkFilter.all,
            nonArchivedCards: cards,
          ),
        ),
      );
      final l10n = lookupL10n(const Locale('en'));
      final actions = [
        (seek, l10n.labelForward),
        (arranged, l10n.myWorkOpenChat),
        (draft, l10n.editDraftTitle),
        (draft, 'Send'),
      ];
      final menusChecked = <String>{};
      for (final (title, label) in actions) {
        final card = _cardOf(title);
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        if (menusChecked.add(title)) {
          await _expectMouseTarget(
            tester,
            _in(card, find.byType(BeaconOverflowMenu)),
            '$title overflow menu',
          );
          await _expectMenuOpensAndCloses(tester, card, (menu) async {
            await _mouseClick(tester, menu);
          }, '$title: a mouse click');
          await _expectMenuOpensAndCloses(tester, card, (menu) async {
            await tester.tap(menu);
          }, '$title: a touch tap');
          await _expectMenuOpensAndCloses(tester, card, (menu) async {
            await _tabTo(tester, menu, '$title overflow menu');
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          }, '$title: Tab + Enter');
        }
        final button = _button(card, label);
        expect(button, findsOneWidget, reason: '$title: $label');
        await _expectMouseTarget(tester, button, label);
        await _tabTo(tester, button, label);
      }
      // Hover and focus never activate an action: nothing was forwarded,
      // sent or opened.
      expect(navigator.intents, isEmpty);

      final card = _cardOf(arranged);
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      expect(
        _paintedStart(tester, _button(card, l10n.myWorkOpenChat)),
        closeTo(_titleStart(tester, card), .5),
        reason: 'A single simple action starts at the identity text edge',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
