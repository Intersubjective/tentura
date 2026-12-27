// From the question about quiet forwards to the setting that answers it for
// everybody, and back. The whole app runs here with its real router; only
// HTTP is faked.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/settings/ui/widget/noisy_wall_tile.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/quiet_forwards_contract.dart';
import '../../support/statement_app_harness.dart';
import '../../support/typography_expectations.dart';
import 'activity_forward_removal_support.dart';
import 'activity_quiet_offer_support.dart';

final _tile = find.byType(NoisyWallTile);
const _title = 'Глушить тех, чьи пересылки я игнорирую';

/// The list of Settings that the tile stands in.
ScrollableState _list(Viewer viewer) =>
    Scrollable.of(viewer.tester.element(_tile));

void _expectWholeTileInView(Viewer viewer) {
  final box = _list(viewer).context.findRenderObject()! as RenderBox;
  final view = box.localToGlobal(Offset.zero) & box.size;
  final tile = viewer.tester.getRect(_tile);
  expect(tile.height, greaterThan(0));
  expect(tile.top, greaterThanOrEqualTo(view.top));
  expect(tile.bottom, lessThanOrEqualTo(view.bottom));
  expect(find.text(_title).hitTestable(), findsOneWidget);
}

void main() {
  // Whether the setting fits the screen is asked in the letters of the app:
  // those of the test font are far wider.
  setUpAll(loadBundledBodyFont);

  group('The link under the question', () {
    quietOfferTest(
      'leads to the setting itself, and Back to the same open question',
      locale: russian,
      size: smallPhone,
      textScale: 1.3,
      body: (viewer) async {
        viewer.expectOffer('Alex');
        final offer = viewer.server.offers.single;
        final late = viewer.server.noisyWallGate = Completer<void>();

        await viewer.press(viewer.settingsLink);
        expect(viewer.app.address, kPathSettings);
        viewer.expectNoOffer(reason: 'Settings is on screen');

        late.complete();
        await viewer.app.settle(rounds: 30);
        _expectWholeTileInView(viewer);
        expect(viewer.tester.takeException(), isNull);
        expect(viewer.server.quietWrites, isEmpty);
        expect(viewer.server.offers, [offer]);

        await viewer.app.goBack();
        expect(viewer.app.address, activityPath);
        viewer.expectOffer('Alex');
        await viewer.press(viewer.quieter);

        expect(viewer.server.askedQuiet(QuietWire.accept), [
          {QuietWire.accept.argument!: offer.id},
        ]);
        viewer.expectNoOffer();
      },
    );

    quietOfferTest(
      'does not change where Settings starts when opened in the usual way',
      locale: russian,
      size: smallPhone,
      textScale: 1.3,
      body: (viewer) async {
        await viewer.press(viewer.settingsLink);
        await viewer.app.settle(rounds: 30);
        expect(_list(viewer).position.pixels, greaterThan(0));
        await viewer.app.goBack();

        await viewer.app.followLink(kPathSettings);
        await viewer.app.settle(rounds: 30);

        expect(viewer.app.address, kPathSettings);
        expect(_list(viewer).position.pixels, 0);
      },
    );

    quietOfferTest(
      'asks the app to navigate once and writes nothing',
      body: (viewer) async {
        final navigator = registerFakeAppNavigator();

        await viewer.press(viewer.settingsLink);

        expect(navigator.intents, hasLength(1));
        expect(
          '${navigator.intents.single}',
          matches(RegExp('setting', caseSensitive: false)),
        );
        expect(viewer.server.quietWrites, isEmpty);
      },
    );
  });

  group('Quieting automatically', () {
    for (final (name, stale) in [
      ('has answered every open offer', false),
      ('hides offers that the server still lists', true),
    ]) {
      quietOfferTest(
        'once switched on, $name',
        locale: russian,
        offersFrom: const [alexForwards, sofiaForwards],
        arrange: (server) => server.keepsStaleOffers = stale,
        body: (viewer) async {
          viewer.expectOffer('Alex');
          await viewer.press(viewer.settingsLink);
          await viewer.press(find.text(_title));
          expect(viewer.server.noisyWall, isTrue);

          await viewer.app.goBack();

          expect(viewer.app.address, activityPath);
          await viewer.watch(const Duration(seconds: 3), viewer.expectNoOffer);
          await viewer.reload();
          viewer.expectNoOffer(reason: 'after a refresh');
          expect(viewer.server.quietWrites, isEmpty);
        },
      );
    }

    quietOfferTest(
      'that is on keeps a listed offer away until it is switched off, even '
      'when the setting is slow to load',
      arrange: (server) => server
        ..noisyWall = true
        ..noisyWallGate = Completer<void>(),
      body: (viewer) async {
        final server = viewer.server;
        await viewer.watch(const Duration(seconds: 2), viewer.expectNoOffer);
        server.noisyWallGate!.complete();
        await viewer.watch(const Duration(seconds: 2), viewer.expectNoOffer);

        // Switched off in another session, and the offer is open.
        server.noisyWall = false;
        await viewer.hintAbout(alexForwards);

        viewer.expectOffer('Alex');
      },
    );

    quietOfferTest(
      'switched on in another session takes the question away',
      body: (viewer) async {
        viewer.expectOffer('Alex');
        viewer.server.noisyWall = true;

        await viewer.hintAbout(alexForwards);

        viewer.expectNoOffer();
      },
    );
  });
}
