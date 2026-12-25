// «My facts» after the viewer changed a fact in the chat it lives in, and
// after a failed load. Facts come over the stubbed wire through the real
// repository; the changes made in the chat go through the app's own use case.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/my_facts_app_harness.dart';

const _phone = Size(375, 667);
const _ru = Locale('ru');

const _requestId = 'Brequest00001';
const _postId = 'Bpost00000001';
const _f1 = 'Ffact00000001';
const _f2 = 'Ffact00000002';

const _keptText = 'Код от ворот 4471';
const _changedText = 'Пароль от Wi-Fi на холодильнике';
const _correctedText = 'Пароль от Wi-Fi теперь в прихожей';

List<Map<String, Object?>> _rows({required bool post}) => [
  savedRow(
    _f2,
    _changedText,
    beaconId: post ? _postId : _requestId,
    beaconKind: post ? 1 : 0,
  ),
  savedRow(_f1, _keptText),
];

/// Opens the chat of [text] from the list, does [inChat] there, goes back.
Future<void> _visitChat(
  WidgetTester tester, {
  required String text,
  required bool post,
  required Future<void> Function(BeaconThreadsCase threads) inChat,
}) async {
  await tester.tap(find.text(text));
  await pumpRealAsync(tester);
  expect(find.text(post ? 'post-page' : 'request-page'), findsOneWidget);

  await tester.runAsync(() => inChat(GetIt.I<BeaconThreadsCase>()));
  await pumpRealAsync(tester);

  await tester.binding.handlePopRoute();
  await pumpRealAsync(tester);
  expect(find.text(post ? 'post-page' : 'request-page'), findsNothing);
  expect(find.text(lookupL10n(_ru).myFactsTitle), findsOneWidget);
}

void main() {
  setUpAll(initializeDateFormatting);

  group('coming back from a chat shows the saved facts as they are now', () {
    for (final (name, post) in [('a Request', false), ('a Post', true)]) {
      testWidgets(
        'a fact removed from my facts in $name is gone from the list',
        (tester) async {
          final wire = await SavedFactsWire.start(
            tester,
            rows: _rows(post: post),
          );
          final router = await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
            locale: _ru,
          );
          await openMyFacts(tester, locale: _ru);
          final list = routerLocation(router).path;

          await _visitChat(
            tester,
            text: _changedText,
            post: post,
            inChat: (threads) => threads.unsaveFact(factCardId: _f2),
          );

          expect(routerLocation(router).path, list);
          expect(find.text(_changedText), findsNothing);
          expect(find.text(_keptText), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('a corrected fact shows the new text', (tester) async {
      final wire = await SavedFactsWire.start(
        tester,
        rows: _rows(post: false),
      );
      await pumpOwnProfileApp(
        tester,
        wire: wire,
        size: _phone,
        locale: _ru,
      );
      await openMyFacts(tester, locale: _ru);

      await _visitChat(
        tester,
        text: _changedText,
        post: false,
        inChat: (threads) => threads.correctFact(
          beaconId: _requestId,
          factCardId: _f2,
          newText: _correctedText,
          baseRevisionSeq: 1,
        ),
      );

      expect(find.text(_correctedText), findsOneWidget);
      expect(find.text(_changedText), findsNothing);
      expect(find.text(_keptText), findsOneWidget);
    });

    for (final (answer, keepRow) in [
      ('keeps it as unavailable', true),
      ('drops it', false),
    ]) {
      testWidgets(
        'a fact removed in the chat no longer shows its old text, when the '
        'server $answer',
        (tester) async {
          final wire = await SavedFactsWire.start(
            tester,
            rows: _rows(post: false),
          );
          wire.keepRemovedRow = keepRow;
          await pumpOwnProfileApp(
            tester,
            wire: wire,
            size: _phone,
            locale: _ru,
          );
          await openMyFacts(tester, locale: _ru);

          await _visitChat(
            tester,
            text: _changedText,
            post: false,
            inChat: (threads) =>
                threads.removeFact(beaconId: _requestId, factCardId: _f2),
          );

          expect(find.text(_changedText), findsNothing);
          expect(find.text(_keptText), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'the list stays on screen at the same scroll position while it '
      'refreshes',
      (tester) async {
        String text(int i) => 'Факт номер $i';
        final wire = await SavedFactsWire.start(
          tester,
          rows: [
            for (var i = 0; i < 30; i++)
              savedRow('Ffact0000${100 + i}', text(i)),
          ],
        );
        await pumpOwnProfileApp(
          tester,
          wire: wire,
          size: _phone,
          locale: _ru,
        );
        await openMyFacts(tester, locale: _ru);
        await tester.scrollUntilVisible(
          find.text(text(15)),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        final top = tester.getTopLeft(find.text(text(15))).dy;

        final held = Completer<void>();
        addTearDown(() {
          if (!held.isCompleted) held.complete();
        });
        wire.holdList = held;
        await _visitChat(
          tester,
          text: text(15),
          post: false,
          inChat: (threads) => threads.unsaveFact(factCardId: 'Ffact0000129'),
        );

        // The new list has not arrived yet.
        expect(find.byType(TenturaCircularProgress), findsNothing);
        expect(tester.getTopLeft(find.text(text(15))).dy, top);

        held.complete();
        await pumpRealAsync(tester);

        expect(find.byType(TenturaCircularProgress), findsNothing);
        expect(tester.getTopLeft(find.text(text(15))).dy, top);
        await tester.scrollUntilVisible(
          find.text(text(28)),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(find.text(text(28)), findsOneWidget);
        expect(find.text(text(29)), findsNothing);
      },
    );
  });

  group('a refresh on return', () {
    Future<SavedFactsWire> openList(WidgetTester tester) async {
      final wire = await SavedFactsWire.start(tester, rows: _rows(post: false));
      await pumpOwnProfileApp(tester, wire: wire, size: _phone, locale: _ru);
      await openMyFacts(tester, locale: _ru);
      return wire;
    }

    testWidgets('that fails leaves the list on screen', (tester) async {
      final wire = await openList(tester);

      await _visitChat(
        tester,
        text: _changedText,
        post: false,
        inChat: (_) async => wire.failList = true,
      );

      expect(find.text(_changedText), findsOneWidget);
      expect(find.text(_keptText), findsOneWidget);
      expect(find.text(lookupL10n(_ru).myWorkRetry), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'that answers late does not bring back a fact removed meanwhile',
      (tester) async {
        final wire = await openList(tester);
        final held = Completer<void>();
        addTearDown(() {
          if (!held.isCompleted) held.complete();
        });
        wire.holdList = held;
        await _visitChat(
          tester,
          text: _changedText,
          post: false,
          inChat: (_) async {},
        );

        await tester.tap(
          inFactRow(_keptText, find.byIcon(Icons.more_vert)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Убрать из моих фактов'));
        await pumpRealAsync(tester);
        held.complete();
        await pumpRealAsync(tester);

        expect(find.text(_keptText), findsNothing);
        expect(find.text(_changedText), findsOneWidget);
      },
    );
  });

  group('a list that failed to load', () {
    testWidgets(
      'offers a retry, again after another failure, and the retry loads the '
      'list',
      (tester) async {
        final wire = await SavedFactsWire.start(
          tester,
          rows: _rows(post: false),
          failList: true,
        );
        await pumpOwnProfileApp(
          tester,
          wire: wire,
          size: _phone,
          locale: _ru,
        );
        await openMyFacts(tester, locale: _ru);
        final retry = find.text(lookupL10n(_ru).myWorkRetry);

        Future<void> tapRetry() async {
          expect(retry, findsOneWidget);
          await tester.ensureVisible(retry);
          await tester.pump();
          await tester.tap(retry);
          await pumpRealAsync(tester);
        }

        await tapRetry();
        expect(find.text(_keptText), findsNothing);

        wire.failList = false;
        await tapRetry();

        expect(find.text(_keptText), findsOneWidget);
        expect(find.text(_changedText), findsOneWidget);
        expect(retry, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
