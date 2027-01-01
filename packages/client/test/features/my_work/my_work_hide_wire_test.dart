import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';

import '../../support/remote_wire_harness.dart';
import 'my_work_offer_wire_support.dart';
import 'requests_title_test_support.dart';

class _Server extends DeskOfferWireServer {
  _Server() {
    viewerIsAuthor = false;
    viewerOfferedHelp = true;
    offers = const [
      DeskWireOffer(offerDeskAuthor, firstDeskQuote, receiptCount: 0),
    ];
  }
  bool hidden = false;
  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    switch (request.operationName) {
      case 'FieldHide':
        hidden = true;
        return {'fieldHide': true};
      case 'FieldUnhide':
        hidden = false;
        return {'fieldUnhide': true};
      case 'FieldHiddenItems':
        return {
          'fieldHiddenItems': [
            if (hidden)
              {
                'targetKind': 0,
                'targetId': offerDeskId,
                'title': offerDeskTitle,
                'authorId': secondDeskHelper.id,
                'authorName': secondDeskHelper.shownName,
                'hiddenAt': '2026-12-30T12:01:00Z',
              },
          ],
        };
      default:
        return super.respond(request);
    }
  }
}

Future<void> _choose(WidgetTester tester, Finder target) async {
  await waitForOfferDesk(
    tester,
    () => target.evaluate().isNotEmpty,
    reason: 'waiting for $target',
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpRequestsTitleTests();
  const phone = Size(375, 667);
  testWidgets('Hide a pending Request and undo without a mounted Field', (
    tester,
  ) async {
    final server = _Server();
    await withOfferDesk(
      tester,
      server,
      (desk, sent, _, _) async {
        await _choose(tester, find.byType(BeaconOverflowMenu));
        await _choose(tester, find.text('Скрыть запрос'));
        await _choose(tester, find.text('На неделю'));
        await waitForOfferDesk(
          tester,
          () => server.hidden && wireOfferCard.evaluate().isEmpty,
          reason: 'hidden pending offer should leave Requests',
        );
        expect(
          sent.singleWhere((r) => r.operationName == 'FieldHide').variables,
          containsPair('duration', 'WEEK'),
        );
        await _choose(tester, find.text('Отменить'));
        await waitForOfferDesk(
          tester,
          () => wireOfferCard.evaluate().isNotEmpty,
          reason: 'undo restores a pending offer',
        );
        expect(
          sent.where((r) => r.operationName == 'FieldUnhide'),
          hasLength(1),
        );
        expect(
          sent.where(
            (r) =>
                r.operationName == 'BeaconArchive' ||
                r.operationName.startsWith('Mark'),
          ),
          isEmpty,
        );
      },
      enableHiding: true,
      locale: const Locale('ru'),
      size: phone,
    );
  });
  testWidgets('A hidden archived offer contributes neither hint nor row', (
    tester,
  ) async {
    final server = _Server()
      ..archivedAt = '2026-11-12T12:00:00Z'
      ..hidden = true;
    await withOfferDesk(
      tester,
      server,
      (desk, sent, _, _) async {
        expect(desk.state.archivedCountHint, 0);
        desk.setFilter(MyWorkFilter.archived);
        await waitForOfferDesk(
          tester,
          () => desk.state.archivedDataFetched,
          reason: 'load archived rows',
        );
        expect(desk.state.archivedCards, isEmpty);
        expect(sent.any((r) => r.operationName == 'MyWorkArchived'), isTrue);
        await desk.hides!.unhide(targetKind: 0, targetId: offerDeskId);
        await waitForOfferDesk(
          tester,
          () => desk.state.archivedCards.isNotEmpty,
          reason: 'return both archive sources as one row',
        );
        expect(desk.state.archivedCountHint, 1);
        expect(desk.state.archivedCards.single.beaconId, offerDeskId);
        expect(desk.state.filter, MyWorkFilter.archived);
        expect(desk.state.nonArchivedCards, isEmpty);
        expect(find.text(offerDeskTitle), findsOneWidget);
      },
      enableHiding: true,
      locale: const Locale('ru'),
      size: phone,
    );
  });
  for (final own in [true, false]) {
    testWidgets('No hide command for author or admitted helper: own=$own', (
      tester,
    ) async {
      final server = _Server()
        ..viewerIsAuthor = own
        ..viewerOfferedHelp = false
        ..offers = const [DeskWireOffer(firstDeskHelper, firstDeskQuote)];
      await withOfferDesk(
        tester,
        server,
        (desk, sent, _, _) async {
          final card = desk.state.nonArchivedCards.single;
          expect(desk.canHide(card.beacon), isFalse);
          final menu = find.byType(BeaconOverflowMenu);
          expect(menu, findsOneWidget);
          expect(tester.widget<BeaconOverflowMenu>(menu).onHideRequest, isNull);
        },
        enableHiding: true,
        locale: const Locale('ru'),
        size: phone,
      );
    });
  }
  for (final size in [phone, const Size(1440, 900)]) {
    testWidgets(
      'Hidden list on cold start at $size restores the pending Request',
      (tester) async {
        await withOfferDesk(
          tester,
          _Server()..hidden = true,
          (desk, sent, _, _) async {
            expect(wireOfferCard, findsNothing);
            if (size == phone) await _choose(tester, find.byIcon(Icons.tune));
            await _choose(tester, find.text('Скрытые'));
            expect(find.text(offerDeskTitle), findsOneWidget);
            expect(find.text(secondDeskHelper.shownName), findsOneWidget);
            expect(find.textContaining('Навсегда'), findsOneWidget);
            await _choose(tester, find.text('Показать снова'));
            await waitForOfferDesk(
              tester,
              () => desk.state.nonArchivedCards.isNotEmpty,
              reason: 'restore from hidden sheet reloads Requests',
            );
            expect(
              sent.where((r) => r.operationName == 'FieldUnhide'),
              hasLength(1),
            );
          },
          enableHiding: true,
          locale: const Locale('ru'),
          size: size,
        );
      },
    );
  }
}
