// Activity asks whether to show somebody's forwards more quietly. The whole
// app runs here over faked HTTP: the question comes from the server's answer,
// and what is pressed is what the server is asked for.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';

import '../../support/quiet_forwards_contract.dart';
import '../../support/statement_app_harness.dart';
import 'activity_forward_removal_support.dart';
import 'activity_quiet_offer_support.dart';

/// Both answers: the button, and what the server is asked for.
final _answers =
    <({String name, Finder Function(Viewer) button, QuietCall call})>[
      (
        name: 'Quieter',
        button: (viewer) => viewer.quieter,
        call: QuietWire.accept,
      ),
      (name: 'No', button: (viewer) => viewer.no, call: QuietWire.decline),
    ];

void main() {
  group('A pending offer', () {
    for (final (locale, question, yes, no, link) in [
      (
        const Locale('en'),
        "You don't respond to forwards from Alex. Show them more quietly?",
        'Quieter',
        'No',
        'Do this automatically — in Settings',
      ),
      (
        russian,
        'Вы не отвечаете на пересылки от Alex. Показывать их тише?',
        'Тише',
        'Нет',
        'Делать это автоматически — в настройках',
      ),
    ]) {
      quietOfferTest(
        'is asked in Activity without blocking it (${locale.languageCode})',
        locale: locale,
        size: smallPhone,
        body: (viewer) async {
          Rect rectOf(String text) {
            final part = find.text(text).hitTestable();
            expect(part, findsOneWidget, reason: text);
            return viewer.tester.getRect(part);
          }

          final asked = rectOf(question);
          final buttons = [rectOf(yes), rectOf(no)];
          final below = rectOf(link);
          for (final button in buttons) {
            expect(button.top, greaterThanOrEqualTo(asked.bottom));
            expect(below.top, greaterThanOrEqualTo(button.bottom));
          }
          expect(viewer.closeOffer, findsOneWidget);

          final request = viewer.server.items.single;
          await viewer.press(viewer.title(request).first);
          expect(viewer.app.address, contains(request.id));
        },
      );
    }

    quietOfferTest(
      "names the person as the viewer's contact, if they are one",
      contactNames: {alexForwards.id: 'Sasha'},
      body: (viewer) async => viewer.expectOffer('Sasha'),
    );

    quietOfferTest(
      'waits until the name of the person can be read',
      known: const [],
      body: (viewer) async {
        await viewer.watch(const Duration(seconds: 2), viewer.expectNoOffer);

        introduce(viewer.app, [alexForwards]);
        await viewer.hintAbout(alexForwards);

        viewer.expectOffer('Alex');
      },
    );

    quietOfferTest(
      'fits a small Russian phone with large text and a long name',
      locale: russian,
      size: smallPhone,
      textScale: 1.3,
      contactNames: {
        alexForwards.id: 'Александра Константиновна Рождественская-Белозёрская',
      },
      body: (viewer) async {
        viewer.expectOffer(
          'Александра Константиновна Рождественская-Белозёрская',
        );
        expect(viewer.tester.takeException(), isNull);
        for (final part in [
          viewer.anyQuestion,
          viewer.quieter,
          viewer.no,
          viewer.settingsLink,
          viewer.closeOffer,
        ]) {
          final place = viewer.tester.getRect(part);
          expect(place.left, greaterThanOrEqualTo(0), reason: '$part');
          expect(place.top, greaterThanOrEqualTo(0), reason: '$part');
          expect(place.right, lessThanOrEqualTo(375), reason: '$part');
          expect(place.bottom, lessThanOrEqualTo(667), reason: '$part');
        }
      },
    );

    quietOfferTest(
      'is still up after 60 seconds, and after a visit to another tab',
      body: (viewer) async {
        viewer.expectOffer('Alex');
        for (var second = 1; second <= 60; second++) {
          await viewer.tester.pump(const Duration(seconds: 1));
          expect(viewer.asks, isTrue, reason: 'after $second s');
        }
        await viewer.app.settle();
        expect(viewer.server.offers, hasLength(1), reason: 'still pending');
        viewer.expectOffer('Alex', reason: 'after 60 s');

        await viewer.toAnotherTab();
        viewer.expectNoOffer(reason: 'another tab is shown');
        await viewer.toActivity();

        viewer.expectOffer('Alex', reason: 'leaving is not closing');
        expect(viewer.server.quietWrites, isEmpty);
      },
    );
  });

  for (final answer in _answers) {
    group('«${answer.name}»', () {
      quietOfferTest(
        'answers the offer once, also by a double tap, and for good',
        body: (viewer) async {
          viewer.expectOffer('Alex');
          final offer = viewer.server.offers.single;

          await viewer.pressTwice(answer.button(viewer));

          expect(viewer.server.askedQuiet(answer.call), [
            {answer.call.argument!: offer.id},
          ]);
          expect(viewer.server.quietWrites, [answer.call.operation]);
          await viewer.expectNoOfferEverAgain();
          expect(viewer.server.quietWrites, hasLength(1));
        },
      );

      quietOfferTest(
        'says so when the server refuses, and can be pressed again',
        arrange: (server) => server
          ..refusalCode = 1000
          ..refused.add(answer.call.operation),
        body: (viewer) async {
          viewer.expectOffer('Alex');
          final offer = viewer.server.offers.single;
          var explained = false;

          await viewer.press(answer.button(viewer));
          await viewer.watch(const Duration(seconds: 15), () {
            explained |= find
                .textContaining(
                  viewer.l10n.errorGenericAction,
                  findRichText: true,
                )
                .hitTestable()
                .evaluate()
                .isNotEmpty;
          });

          expect(explained, isTrue, reason: 'the error was shown');
          viewer.expectOffer('Alex', reason: 'it is still unanswered');
          viewer.server.refused.clear();
          await viewer.press(answer.button(viewer));

          expect(viewer.server.askedQuiet(answer.call), [
            {answer.call.argument!: offer.id},
            {answer.call.argument!: offer.id},
          ]);
          viewer.expectNoOffer();
        },
      );

      quietOfferTest(
        'just ends the question when the offer is no longer open',
        body: (viewer) async {
          viewer.expectOffer('Alex');
          viewer.server.withdrawOffers(alexForwards);

          await viewer.press(answer.button(viewer));

          expect(viewer.server.askedQuiet(answer.call), hasLength(1));
          await viewer.watch(const Duration(seconds: 2), () {
            viewer.expectNoOffer();
            expect(find.byType(SnackBar), findsNothing, reason: 'no error');
          });
        },
      );
    });
  }

  group('Offers about two people', () {
    quietOfferTest(
      'are asked one after the other, each with its own answer',
      offersFrom: const [alexForwards, sofiaForwards],
      body: (viewer) async {
        final [first, second] = viewer.server.offers;
        viewer.expectOffer('Alex');

        await viewer.press(viewer.quieter);
        viewer.expectOffer('Sofia');
        expect(viewer.server.askedQuiet(QuietWire.accept), [
          {QuietWire.accept.argument!: first.id},
        ]);

        await viewer.press(viewer.no);
        viewer.expectNoOffer();
        expect(viewer.server.askedQuiet(QuietWire.decline), [
          {QuietWire.decline.argument!: second.id},
        ]);
        expect(viewer.server.quietWrites, hasLength(2));
      },
    );

    quietOfferTest(
      'are asked one after the other when the first is closed',
      offersFrom: const [alexForwards, sofiaForwards],
      body: (viewer) async {
        viewer.expectOffer('Alex');

        await viewer.press(viewer.closeOffer);

        viewer.expectOffer('Sofia');
        expect(viewer.server.quietWrites, isEmpty);
      },
    );
  });

  group('Closing the question', () {
    quietOfferTest(
      'answers nothing, and keeps that offer away while signed in',
      body: (viewer) async {
        viewer.expectOffer('Alex');

        await viewer.press(viewer.closeOffer);

        await viewer.expectNoOfferEverAgain();
        expect(viewer.server.quietWrites, isEmpty);
        expect(viewer.server.offers, hasLength(1), reason: 'still pending');

        viewer.server.addOffer(sofiaForwards);
        await viewer.hintAbout(sofiaForwards);
        viewer.expectOffer('Sofia', reason: 'another offer is a new question');
      },
    );

    quietOfferTest(
      'is forgotten when another account signs in, whose own offer is shown',
      arrange: (server) => server.addOffer(sofiaForwards, to: accountB),
      body: (viewer) async {
        viewer.expectOffer('Alex');
        await viewer.press(viewer.closeOffer);
        viewer.expectNoOffer();

        await viewer.app.switchTo(accountB);
        await viewer.app.followLink(activityPath);
        viewer.expectOffer('Sofia');

        await viewer.app.switchTo(accountA);
        await viewer.app.followLink(activityPath);
        viewer.expectOffer('Alex');
        expect(viewer.server.quietWrites, isEmpty);
      },
    );
  });

  quietOfferTest(
    'A question on screen goes when another account signs in',
    body: (viewer) async {
      viewer.expectOffer('Alex');

      await viewer.app.switchTo(accountB);
      await viewer.app.followLink(activityPath);

      await viewer.watch(const Duration(seconds: 2), viewer.expectNoOffer);
    },
  );

  group('An offer is asked only in Activity', () {
    for (final (name, path) in [
      ('another tab', kPathMyWork),
      ('Settings', kPathSettings),
    ]) {
      quietOfferTest(
        'and not on $name, whether it was there before or has just come',
        path: path,
        body: (viewer) async {
          expect(viewer.app.address, path);
          viewer.expectNoOffer();
          viewer.server.addOffer(sofiaForwards);
          await viewer.hintAbout(sofiaForwards);
          await viewer.watch(const Duration(seconds: 2), viewer.expectNoOffer);

          await viewer.app.followLink(activityPath);

          viewer.expectOffer('Alex');
        },
      );
    }
  });

  quietOfferTest(
    'A question is not repeated on return to Activity while it is unknown '
    'whether forwards are quieted automatically by now',
    arrange: (server) => server.keepsStaleOffers = true,
    body: (viewer) async {
      viewer.expectOffer('Alex');
      await viewer.toAnotherTab();
      final gate = Completer<void>();
      viewer.server
        ..noisyWall = true
        ..noisyWallGate = gate;

      await viewer.toActivity();
      await viewer.watch(const Duration(seconds: 1), viewer.expectNoOffer);
      gate.complete();

      await viewer.watch(const Duration(seconds: 2), viewer.expectNoOffer);
    },
  );

  group('With Activity open', () {
    quietOfferTest(
      'a new offer is asked about as soon as the server says so',
      offersFrom: const [],
      body: (viewer) async {
        viewer
          ..expectNoOffer()
          ..server.addOffer(alexForwards);

        await viewer.hintAbout(alexForwards);

        viewer.expectOffer('Alex');
      },
    );

    quietOfferTest(
      'a question goes away when its offer is no longer listed',
      body: (viewer) async {
        viewer.expectOffer('Alex');
        viewer.server.withdrawOffers(alexForwards);

        await viewer.hintAbout(alexForwards);

        viewer.expectNoOffer();
        expect(viewer.server.quietWrites, isEmpty);
      },
    );
  });
}
