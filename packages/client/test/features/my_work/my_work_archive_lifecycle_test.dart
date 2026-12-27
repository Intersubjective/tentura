import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

import '../../support/burst_coalescer_test_timing.dart';
import '../../support/phone_surface.dart';
import '../../support/popup_menu_geometry.dart';
import '../../support/remote_wire_harness.dart';
import 'my_work_offer_wire_support.dart';
import 'requests_title_test_support.dart';

final _card = find.byWidgetPredicate(
  (widget) => widget is MyWorkCardRouter && widget.vm.beaconId == offerDeskId,
);
const _viewerOffer = DeskWireOffer(
  offerDeskAuthor,
  firstDeskQuote,
  receiptCount: 0,
);
const _otherOffer = DeskWireOffer(
  firstDeskHelper,
  secondDeskQuote,
  receiptCount: 0,
);
const _archiveTime = '2026-11-12T12:00:00Z';
const _responseTime = '2026-11-13T12:00:00Z';

// Distinct test translations prove the archive snackbar reads the shared Undo
// key, rather than a feature-specific copy that translates to the same text.
const _englishArchiveUndo = 'Put back';
const _russianArchiveUndo = 'Вернуть';

mixin _ArchiveUndoCopy on L10n {
  @override
  String get peopleTagsUndo =>
      localeName == 'ru' ? _russianArchiveUndo : _englishArchiveUndo;
}

class _ArchiveEnglish extends L10nEn with _ArchiveUndoCopy {}

class _ArchiveRussian extends L10nRu with _ArchiveUndoCopy {}

class _ArchiveCopyDelegate extends LocalizationsDelegate<L10n> {
  const _ArchiveCopyDelegate();

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == 'en' || locale.languageCode == 'ru';

  @override
  Future<L10n> load(Locale locale) => SynchronousFuture<L10n>(
    locale.languageCode == 'ru' ? _ArchiveRussian() : _ArchiveEnglish(),
  );

  @override
  bool shouldReload(_ArchiveCopyDelegate old) => false;
}

DeskOfferWireServer _helperDesk({String? archivedAt}) => DeskOfferWireServer()
  ..viewerIsAuthor = false
  ..viewerOfferedHelp = true
  ..archivedAt = archivedAt
  ..offers = [_viewerOffer, _otherOffer];

Future<void> _filter(WidgetTester tester, String label) async {
  final chip = requestsChip(label);
  expect(chip, findsOneWidget);
  await tester.ensureVisible(chip);
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

List<Map<String, dynamic>> _writes(List<WireSent> sent, String operation) => [
  for (final request in sent)
    if (request.operationName == operation) request.variables,
];

Future<void> _openMenu(WidgetTester tester) async {
  expect(_card, findsOneWidget);
  final menu = descendantOf(_card, find.byType(BeaconOverflowMenu));
  await tester.ensureVisible(menu);
  await tester.tap(menu);
  await tester.pumpAndSettle();
}

Future<void> _archiveHelping(WidgetTester tester, List<WireSent> sent) async {
  await _openMenu(tester);
  expect(
    overflowMenuShowsLabel(tester, 'Archive'),
    isTrue,
    reason: 'A pending helper can archive from the overflow',
  );
  await tapOverflowMenuLabel(tester, 'Archive');
  await waitForOfferDesk(
    tester,
    () => _card.evaluate().isEmpty,
    reason: 'The Request leaves Helping after personal archive',
  );
  expect(_writes(sent, 'BeaconArchive'), [
    {'beaconId': offerDeskId},
  ]);
}

Future<void> _undo(WidgetTester tester, List<WireSent> sent) async {
  await tester.pumpAndSettle();
  expect(
    find.byType(SnackBar),
    findsOneWidget,
    reason: 'Archive offers Undo in a snackbar',
  );
  final snackbar = find.byType(SnackBar);
  final locale = Localizations.localeOf(tester.element(snackbar));
  final undo = descendantOf(snackbar, find.byType(SnackBarAction));
  expect(undo, findsOneWidget);
  expect(
    tester.widget<SnackBarAction>(undo).label,
    locale.languageCode == 'ru' ? _russianArchiveUndo : _englishArchiveUndo,
    reason: 'Archive uses the shared Undo action translation',
  );
  expect(undo.hitTestable(), findsOneWidget);
  await tester.tap(undo);
  await waitForOfferDesk(
    tester,
    () => _card.evaluate().isNotEmpty,
    reason: 'Undo restores the Request without a manual refresh',
  );
  expect(_writes(sent, 'BeaconUnarchive'), [
    {'beaconId': offerDeskId, 'userId': requestsTestViewerId},
  ]);
}

void main() {
  setUpRequestsTitleTests();

  testWidgets(
    'a pending helper can hide an open Request in their personal archive',
    (tester) async {
      final server = _helperDesk();
      await withOfferDesk(tester, server, (desk, sent, _, _) async {
        await _filter(tester, 'Helping');
        expect(
          tester.widget<MyWorkCardRouter>(_card).vm.offerHelpMessage,
          firstDeskQuote,
        );
        await _archiveHelping(tester, sent);
        await _filter(tester, 'Active');
        expect(_card, findsNothing);
        await _filter(tester, 'Archived');
        await waitForOfferDesk(
          tester,
          () => _card.evaluate().isNotEmpty,
          reason: 'The personal archive contains the hidden Request',
        );
        final vm = tester.widget<MyWorkCardRouter>(_card).vm;
        expect(vm.viewerArchived, isTrue);
        expect(vm.beacon.status, BeaconStatus.open);
        expect(descendantOf(_card, find.text('Restore')), findsOneWidget);
        expect(_writes(sent, 'BeaconWithdraw'), isEmpty);
        expect(_writes(sent, 'BeaconUnarchive'), isEmpty);
      });
    },
  );

  testWidgets('Undo returns a personally archived open Request to Helping', (
    tester,
  ) async {
    await withOfferDesk(tester, _helperDesk(), (desk, sent, _, _) async {
      await _filter(tester, 'Helping');
      await _archiveHelping(tester, sent);
      await _undo(tester, sent);
      expect(tester.widget<MyWorkCardRouter>(_card).vm.viewerArchived, isFalse);
      await _filter(tester, 'Archived');
      await waitForOfferDesk(
        tester,
        () => desk.state.archivedDataFetched,
        reason: 'The archive projection has loaded after Undo',
      );
      expect(_card, findsNothing);
      expect(desk.state.archivedCards, isEmpty);
    }, localizationsOverride: const _ArchiveCopyDelegate());
  });

  testWidgets(
    'only a new response to my own offer brings the Request back to Helping',
    (tester) async {
      final server = _helperDesk(archivedAt: _archiveTime);
      await withOfferDesk(tester, server, (desk, sent, _, _) async {
        await _filter(tester, 'Archived');
        await waitForOfferDesk(
          tester,
          () => _card.evaluate().isNotEmpty,
          reason: 'The Request starts archived for this helper',
        );
        expect(
          tester.widget<MyWorkCardRouter>(_card).vm.viewerArchived,
          isTrue,
        );
        await _filter(tester, 'Helping');
        expect(_card, findsNothing);

        Future<void> deliverResponse(
          DeskWireOffer recipient,
          String when,
        ) async {
          final before = sent.length;
          server.updatedAt = when;
          server.offers = [
            for (final offer in server.offers)
              if (offer.person.id == recipient.person.id)
                DeskWireOffer(
                  offer.person,
                  offer.quote,
                  receiptCount: 0,
                  resolved: true,
                  responseAt: when,
                )
              else
                offer,
          ];
          server.invalidate(RealtimeEntityKind.inboxItem);
          await waitForOfferDesk(
            tester,
            () =>
                sent
                    .skip(before)
                    .any((request) => request.operationName == 'MyWorkInit') &&
                !desk.state.refreshingDecisions,
            reason: 'New activity reaches the live desk projection',
          );
          expect(desk.state.refreshError, isNull);
        }

        // An old response to me must not supersede the later personal archive.
        await deliverResponse(_viewerOffer, '2026-11-11T13:00:00Z');
        expect(_card, findsNothing);
        // A newer response to somebody else (including the Request's newer
        // updated_at) still does not override this viewer's archive.
        await deliverResponse(_otherOffer, _responseTime);
        expect(_card, findsNothing);
        await _filter(tester, 'Archived');
        await waitForOfferDesk(
          tester,
          () => _card.evaluate().isNotEmpty,
          reason: 'Unrelated activity leaves the Request in Archived',
        );
        expect(
          tester.widget<MyWorkCardRouter>(_card).vm.viewerArchived,
          isTrue,
        );
        await _filter(tester, 'Helping');

        await deliverResponse(_viewerOffer, '2026-11-14T12:00:00Z');
        expect(
          _card,
          findsOneWidget,
          reason: 'A newer response addressed to me brings the Request back',
        );
        final vm = tester.widget<MyWorkCardRouter>(_card).vm;
        expect(vm.viewerArchived, isFalse);
        expect(vm.beacon.status, BeaconStatus.open);
        await _filter(tester, 'Archived');
        await waitForOfferDesk(
          tester,
          () => desk.state.archivedDataFetched,
          reason: 'The post-activity archive projection is ready',
        );
        expect(_card, findsNothing);
      });
    },
  );

  testWidgets(
    'archiving a finished Request offers Undo for the same viewer and Request',
    (tester) async {
      await usePhoneSurface(tester);
      final server = DeskOfferWireServer()..status = BeaconStatus.closed;
      await withOfferDesk(
        tester,
        server,
        (desk, sent, _, _) async {
          expect(_card, findsOneWidget);
          final l10n = L10n.of(tester.element(_card))!;
          // A phone keeps finished cards short: archiving is in the menu.
          expect(
            descendantOf(_card, find.text(l10n.myWorkArchive)),
            findsNothing,
          );
          await _openMenu(tester);
          await tapOverflowMenuLabel(tester, l10n.myWorkArchive);
          await waitForOfferDesk(
            tester,
            () => _card.evaluate().isEmpty,
            reason: 'Archive removes a finished Request from Active',
          );
          expect(_writes(sent, 'BeaconArchive'), [
            {'beaconId': offerDeskId},
          ]);
          await _undo(tester, sent);
          expect(
            tester.widget<MyWorkCardRouter>(_card).vm.beacon.status,
            BeaconStatus.closed,
          );
        },
        locale: const Locale('ru'),
        localizationsOverride: const _ArchiveCopyDelegate(),
      );
    },
  );

  testWidgets('a slow reply to a coalesced closure still reaches the desk', (
    tester,
  ) async {
    final server = DeskOfferWireServer()..status = BeaconStatus.reviewOpen;
    final finished = find.text(
      lookupL10n(const Locale('en')).myWorkSectionFinished,
    );
    await withOfferDesk(tester, server, (desk, _, _, _) async {
      expect(finished, findsNothing);
      // A loaded test host answers late, on top of the coalescer window.
      final reply = Completer<void>();
      server
        ..holds['MyWorkInit'] = reply
        ..status = BeaconStatus.closed
        ..invalidate(RealtimeEntityKind.beacon);
      final late = Timer(
        BurstCoalescer.window + const Duration(seconds: 2),
        reply.complete,
      );
      addTearDown(late.cancel);
      await waitForOfferDesk(
        tester,
        () => finished.evaluate().isNotEmpty,
        reason: 'A late reply is slow, not lost',
      );
      expect(server.releasedGates, [reply]);
    });
  });

  for (final helping in [false, true]) {
    testWidgets(
      'closing Final check moves the ${helping ? 'Helping' : 'Active'} card to Finished once and keeps Archive with Undo',
      (tester) async {
        final server = (helping ? _helperDesk() : DeskOfferWireServer())
          ..status = BeaconStatus.reviewOpen;
        final finished = find.text(
          lookupL10n(const Locale('en')).myWorkSectionFinished,
        );
        await withOfferDesk(tester, server, (desk, sent, _, _) async {
          if (helping) await _filter(tester, 'Helping');
          expect(_card, findsOneWidget);
          expect(finished, findsNothing);
          final before = sent.length;
          final projections = <List<MyWorkCardViewModel>>[];
          final firstLoadFrames = <bool>[];
          final subscription = desk.stream.listen((state) {
            firstLoadFrames.add(!state.firstLoadDone || state.isLoading);
            projections.add([
              ...state.nonArchivedCards.where(
                (vm) => vm.beaconId == offerDeskId,
              ),
              ...state.archivedCards.where((vm) => vm.beaconId == offerDeskId),
            ]);
          });
          try {
            server.status = BeaconStatus.closed;
            server.invalidate(RealtimeEntityKind.beacon);
            await waitForOfferDesk(
              tester,
              () =>
                  !desk.state.refreshingDecisions &&
                  finished.evaluate().isNotEmpty,
              reason: 'Final check closure updates the already-mounted desk',
            );
            // Keep observing through a second hint window so a redundant
            // queued/coalesced desk read cannot escape the request budget.
            await Future<void>.delayed(burstCoalescerSettleTimeout);
            await tester.pumpAndSettle();
            expect(projections, isNotEmpty);
            expect(firstLoadFrames, everyElement(isFalse));
            final reads = sent
                .skip(before)
                .map((request) => request.operationName)
                .toList();
            for (final operation in ['MyWorkInit', 'MyWorkAttention']) {
              expect(
                reads.where((name) => name == operation),
                hasLength(lessThanOrEqualTo(1)),
                reason: 'One invalidation may refresh the desk once: $reads',
              );
            }
            expect(reads, isNot(contains('MyWorkArchived')));
            expect(projections.map((rows) => rows.length), everyElement(1));
            expect(_card, findsOneWidget);
            expect(finished, findsOneWidget);
          } finally {
            await subscription.cancel();
          }
          await _openMenu(tester);
          await tapOverflowMenuLabel(tester, 'Archive');
          await waitForOfferDesk(
            tester,
            () => _card.evaluate().isEmpty,
            reason: 'The finished row can still be archived',
          );
          expect(_writes(sent, 'BeaconArchive'), [
            {'beaconId': offerDeskId},
          ]);
          await _undo(tester, sent);
          expect(_card, findsOneWidget);
          expect(finished, findsOneWidget);
        }, localizationsOverride: const _ArchiveCopyDelegate());
      },
    );
  }
}
