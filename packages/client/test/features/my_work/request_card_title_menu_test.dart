// The Request card title and its ⋮ menu (#1623): the first title line ends
// before the menu, the second one uses the width below it, and the menu keeps
// its whole 48×48 target. Measured on painted glyphs, not on widget boxes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/my_work/domain/derive_my_work_cards.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import '../../support/phone_surface.dart';
import 'requests_title_test_support.dart';

const _long =
    'Помочь донести тяжёлую коробку с книгами до машины и потом разобрать '
    'старый шкаф на балконе у соседей в субботу утром, если не будет дождя';
const _short = 'Забор';

Future<Finder> _mount(
  WidgetTester tester,
  String title, {
  required Size size,
  double textScale = 1,
}) async {
  final now = DateTime.now();
  await mountRequests(
    tester,
    stubRequestsDesk(
      loadedRequests().copyWith(
        nonArchivedCards: buildNonArchivedViewModels(
          authoredNonArchived: [
            Beacon.empty.copyWith(
              id: 'Btitle000001',
              title: title,
              author: const Profile(
                id: requestsTestViewerId,
                displayName: requestsTestViewerName,
              ),
              status: BeaconStatus.open,
              createdAt: now,
              updatedAt: now,
            ),
          ],
          helpOfferedNonArchived: const [],
        ),
      ),
    ),
    size: size,
    locale: const Locale('ru'),
    textScale: textScale,
  );
  final card = find.ancestor(
    of: find.text(title),
    matching: find.byType(BeaconCardShell),
  );
  expect(card, findsOneWidget);
  return card;
}

void main() {
  setUpRequestsTitleTests();

  for (final (size, scale) in [
    (kPhoneSurface, 1.0),
    (kPhoneSurface, 1.3),
    (requestsDesktop, 1.0),
  ]) {
    testWidgets(
      'title line 1 clears ⋮ and line 2 runs under it, RU '
      '${size.width.toInt()}×${size.height.toInt()} at $scale×',
      (tester) async {
        final card = await _mount(tester, _long, size: size, textScale: scale);
        final menu = tester.getRect(
          descendantOf(card, find.byType(BeaconOverflowMenu)),
        );
        final glyph = tester.getRect(
          descendantOf(card, find.byIcon(Icons.more_vert)),
        );
        final lines = paintedLines(tester, _long);
        expect(lines.length, greaterThanOrEqualTo(2));
        expect(
          lines.first.right,
          lessThanOrEqualTo(menu.left + .5),
          reason: 'Line 1 is level with the menu',
        );
        expect(
          lines[1].right,
          greaterThan(menu.left),
          reason: 'Line 2 uses the width under the menu',
        );
        expect(lines[1].overlaps(glyph), isFalse);
        expect(
          lines[1].right,
          lessThanOrEqualTo(requestCardInset(tester, card).right + .5),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the whole 48×48 menu target opens the menu beside a one-line '
      'title, RU 375×667', (tester) async {
    final card = await _mount(tester, _short, size: kPhoneSurface);
    final menu = tester.getRect(
      descendantOf(card, find.byType(BeaconOverflowMenu)),
    );
    expect(menu.size, const Size.square(48));
    await tester.tapAt(menu.bottomLeft + const Offset(2, -2));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
