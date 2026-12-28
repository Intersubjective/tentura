import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_pinned_fact_visibility_mark.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

import '../beacon_threads/room_cubit_fakes.dart';
import 'beacon_view_screen_harness.dart';
import 'pinned_facts_carousel_fixtures.dart';
import 'request_overview_fixtures.dart';

const _count = 12;
final _overview = find.byType(BeaconNowSurface);
Finder _card(int index) => factCardWithText(_overview, factText(index));
final _facts = List.generate(_count, carouselFact);

class _LinkRecorder implements PlatformRepositoryPort {
  final launches = <Uri>[];

  @override
  Future<String> getAppVersion() async => 'test';

  @override
  Future<String> getStringFromClipboard() async => '';

  @override
  Future<void> launchUri(Uri uri) async => launches.add(uri);

  @override
  Future<void> launchUserLink(Uri uri) async => launches.add(uri);
}

class _DownloadRecorder extends FakeBeaconThreadsRepository {
  _DownloadRecorder() : super(userId: kBeaconViewHarnessAuthorId);

  final requests = <String>[];

  @override
  Future<Uint8List> downloadRoomAttachmentBytes(String attachmentId) async {
    requests.add(attachmentId);
    throw StateError('The test does not write downloaded files');
  }
}

void _expectFullyVisible(WidgetTester tester, Finder card) {
  expect(card, findsOneWidget);
  final viewport = tester.getRect(horizontalFacts);
  final bounds = tester.getRect(card);
  expect(bounds.left, greaterThanOrEqualTo(viewport.left - 1));
  expect(bounds.right, lessThanOrEqualTo(viewport.right + 1));
  expect(card.hitTestable(), findsOneWidget);
}

Future<void> _dragLeft(WidgetTester tester, PointerDeviceKind kind) async {
  final rect = tester.getRect(horizontalFacts);
  await tester.dragFrom(
    Offset(rect.right - rect.width * .15, rect.center.dy),
    Offset(-rect.width * .7, 0),
    kind: kind,
  );
  await tester.pumpAndSettle();
}

Future<void> _dragToEnd(WidgetTester tester, PointerDeviceKind kind) async {
  final position = scrollPosition(tester, horizontalFacts);
  for (var i = 0; i < 30 && position.extentAfter > 1; i++) {
    await _dragLeft(tester, kind);
  }
  _expectFullyVisible(tester, _card(_count - 1));
}

Future<void> _tab(WidgetTester tester, {bool reverse = false}) async {
  if (reverse) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (reverse) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

BeaconPinnedFactCard? _focusedCard() {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (node is FocusScopeNode || context == null) return null;
  for (final element in carouselCards.evaluate()) {
    if (context == element ||
        context.findAncestorWidgetOfExactType<BeaconPinnedFactCard>() ==
            element.widget ||
        // A card can own a focus target or be wrapped by one.
        element.findAncestorWidgetOfExactType<Focus>() == context.widget ||
        element.findAncestorWidgetOfExactType<InkWell>() == context.widget) {
      return element.widget as BeaconPinnedFactCard;
    }
  }
  return null;
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  group('Overview pinned facts carousel', () {
    for (final size in [carouselPhone, carouselDesktop]) {
      final width = size.width.toInt();

      testWidgets(
        'long fact previews fit and open the sheet at $width px and 2x text',
        (
          tester,
        ) async {
          const locale = Locale('ru');
          final facts = [
            for (var i = 0; i < 2; i++)
              carouselFact(
                i,
                text: List.filled(40, 'Инструкция $i').join('\n'),
              ),
          ];
          await pumpFactOverview(
            tester,
            facts.reversed.toList(),
            size: size,
            locale: locale,
            textScaler: const TextScaler.linear(2),
          );
          await revealCarousel(tester);
          expect(tester.takeException(), isNull);
          final viewport = scrollPosition(tester, horizontalFacts);
          for (final (index, fact) in facts.indexed) {
            final card = factCardWithText(_overview, fact.factText);
            if (index > 0) {
              for (var n = 0; n < 8 && viewport.extentAfter > 1; n++) {
                await _dragLeft(tester, PointerDeviceKind.touch);
              }
            }
            _expectFullyVisible(tester, card);
            final body = insideFactSurface(
              card,
              find.text(fact.factText, findRichText: true),
            );
            expect(body, findsOneWidget);
            expect(
              tester.renderObject<RenderParagraph>(body).textScaler.scale(16),
              32,
            );
            expect(
              insideFactSurface(
                card,
                find.text(
                  lookupL10n(locale).beaconRoomFactCardVisibilityPublic,
                  findRichText: true,
                ),
              ),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          }
          await tester.tap(factCardWithText(_overview, facts.last.factText));
          await tester.pumpAndSettle();
          expect(
            find.text(lookupL10n(locale).beaconFactsSheetTitle),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('the next fact peeks into the viewport at $width px', (
        tester,
      ) async {
        await pumpFactOverview(tester, _facts, size: size);
        await revealCarousel(tester);
        final viewport = tester.getRect(horizontalFacts);
        final position = scrollPosition(tester, horizontalFacts);
        expect(position.pixels, position.minScrollExtent);
        _expectFullyVisible(tester, _card(0));
        final peek = carouselCards
            .evaluate()
            .map((e) => tester.getRect(find.byWidget(e.widget)))
            .where(
              (rect) =>
                  rect.left > tester.getRect(_card(0)).left &&
                  viewport.right - rect.left >= 16 &&
                  rect.right > viewport.right + 1,
            );
        expect(peek, isNotEmpty);
      });

      testWidgets('one fact fits without horizontal scrolling at $width px', (
        tester,
      ) async {
        await pumpFactOverview(tester, _facts.take(1).toList(), size: size);
        final card = _card(0);
        expect(card, findsOneWidget);
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        if (horizontalFacts.evaluate().isNotEmpty) {
          _expectFullyVisible(tester, card);
          expect(scrollPosition(tester, horizontalFacts).maxScrollExtent, 0);
        } else {
          final bounds = tester.getRect(card);
          final viewport = tester.getRect(overviewScrollable);
          expect(bounds.left, greaterThanOrEqualTo(viewport.left));
          expect(bounds.right, lessThanOrEqualTo(viewport.right));
          expect(card.hitTestable(), findsOneWidget);
        }
      });

      for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
        testWidgets(
          '${kind.name} drags reveal the last fact without opening the sheet at $width px',
          (
            tester,
          ) async {
            await pumpFactOverview(tester, _facts, size: size);
            await revealCarousel(tester);
            final position = scrollPosition(tester, horizontalFacts);
            final start = position.pixels;
            await _dragLeft(tester, kind);
            expect(position.pixels, greaterThan(start));
            expect(factsSheetTitle, findsNothing);
            await _dragToEnd(tester, kind);
            expect(factsSheetTitle, findsNothing);
          },
        );
      }

      for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
        testWidgets(
          'the sheet opens at either end of the carousel at $width px on ${platform.name}',
          (
            tester,
          ) async {
            await pumpFactOverview(
              tester,
              _facts,
              size: size,
              platform: platform,
            );
            await revealCarousel(tester);
            await tester.tap(_card(0));
            await tester.pumpAndSettle();
            expectCardInFactsSheet(tester, factText(0));
            Navigator.of(tester.element(factsSheetTitle)).pop();
            await tester.pumpAndSettle();

            await _dragToEnd(tester, PointerDeviceKind.touch);
            await tester.tap(_card(_count - 1));
            await tester.pumpAndSettle();
            expectCardInFactsSheet(tester, factText(_count - 1));

            // The targeted opening is a scroll position, not a filtered list.
            final last = factCardWithText(factsSheet, factText(_count - 1));
            final list = find
                .ancestor(of: last, matching: find.byType(Scrollable))
                .first;
            final position = scrollPosition(tester, list);
            final seen = <String>{};
            for (var step = 0; step < 60; step++) {
              final cards = insideFactSurface(
                factsSheet,
                find.byType(BeaconPinnedFactCard),
              );
              final onScreen = cards.hitTestable().evaluate().map(
                (e) => (e.widget as BeaconPinnedFactCard).fact.factText,
              );
              expect(onScreen.toSet(), hasLength(onScreen.length));
              seen.addAll(onScreen);
              if (position.extentBefore <= 1) break;
              await tester.timedDragFrom(
                tester.getRect(list).center -
                    Offset(0, position.viewportDimension / 4),
                Offset(0, position.viewportDimension / 3),
                const Duration(milliseconds: 500),
              );
              await tester.pumpAndSettle();
            }
            expect(seen, {for (final fact in _facts) fact.factText});
            expectCardInFactsSheet(tester, factText(0));

            final first = factCardWithText(factsSheet, factText(0));
            if (platform == TargetPlatform.macOS) {
              // Desktop preserves text selection; open Manage via the existing
              // hover control rather than long-pressing selectable text.
              final mouse = await tester.createGesture(
                kind: PointerDeviceKind.mouse,
              );
              await mouse.addPointer(location: tester.getCenter(first));
              await tester.pumpAndSettle();
              await tester.tap(
                insideFactSurface(
                  first,
                  find.byTooltip(factL10n.beaconRoomFactManageSheetTitle),
                ),
              );
              await mouse.removePointer();
            } else {
              await tester.longPress(first);
            }
            await tester.pumpAndSettle();
            expect(
              find.text(factL10n.beaconRoomFactManageSheetTitle),
              findsOneWidget,
            );
            for (final action in [
              factL10n.beaconRoomFactCardActionEdit,
              factL10n.beaconRoomFactCardActionRemove,
              factL10n.beaconRoomFactCardActionEditHistory,
            ]) {
              expect(find.text(action), findsOneWidget);
            }
            Navigator.of(
              tester.element(
                find.text(factL10n.beaconRoomFactManageSheetTitle),
              ),
            ).pop();
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(TestIds.key(TestIds.beaconFactsAdd)));
            await tester.pumpAndSettle();
            expect(
              find.byKey(TestIds.key(TestIds.beaconFactsAddNew)).hitTestable(),
              findsOneWidget,
            );
            expect(
              find.byKey(TestIds.key(TestIds.beaconFactsAddPick)).hitTestable(),
              findsOneWidget,
            );
            await tester.tap(
              find.byKey(TestIds.key(TestIds.beaconFactsAddNew)),
            );
            await tester.pumpAndSettle();
            expect(
              find.text(factL10n.beaconFactsComposerTitle),
              findsOneWidget,
            );
          },
        );
      }
    }

    testWidgets(
      'only active facts are shown, newest first from left to right',
      (
        tester,
      ) async {
        final edited = carouselFact(1).copyWith(
          status: BeaconFactCardStatusBits.corrected,
          updatedAt: kBeaconViewHarnessNow.add(const Duration(hours: 1)),
        );
        await pumpFactOverview(tester, [
          carouselFact(0),
          carouselFact(2, status: BeaconFactCardStatusBits.removed),
          edited,
        ], size: carouselDesktop);
        await revealCarousel(tester);
        expect(carouselCards, findsNWidgets(2));
        _expectFullyVisible(tester, _card(1));
        _expectFullyVisible(tester, _card(0));
        expect(
          tester.getRect(_card(1)).right,
          lessThanOrEqualTo(tester.getRect(_card(0)).left),
        );
        expect(_card(2), findsNothing);
      },
    );

    for (final (removedOnly, asCoordinator) in [
      (false, true),
      (true, true),
      (false, false),
      (true, false),
    ]) {
      testWidgets(
        '${removedOnly ? 'removed-only' : 'empty'} facts leave no Overview section ${asCoordinator ? 'for a coordinator' : 'for a reader'}',
        (
          tester,
        ) async {
          final harness = await pumpFactOverview(tester, [
            if (removedOnly)
              carouselFact(0, status: BeaconFactCardStatusBits.removed),
          ], asCoordinator: asCoordinator);
          final state = harness.beaconViewCubit.state;
          expect(state.canCoordinateInBeaconRoom, asCoordinator);
          void expectAbsent() {
            expect(carouselCards, findsNothing);
            expect(factsOpen, findsNothing);
            expect(horizontalFacts, findsNothing);
            expect(
              inOverviewBody(find.text(factL10n.beaconFactsSheetEmpty)),
              findsNothing,
            );
            expect(
              inOverviewBody(find.text(factL10n.beaconFactsAddFact)),
              findsNothing,
            );
            expect(
              inOverviewBody(find.text('Pinned · 0', findRichText: true)),
              findsNothing,
            );
          }

          expectAbsent();
          harnessSetBeaconViewState(
            harness.beaconViewCubit,
            state.copyWith(factCards: [carouselFact(0)]),
          );
          await tester.pumpAndSettle();
          expect(_card(0), findsOneWidget);
          harnessSetBeaconViewState(harness.beaconViewCubit, state);
          await tester.pumpAndSettle();
          expectAbsent();
        },
      );
    }

    for (final count in [1, 2, _count]) {
      testWidgets('the Overview facts key opens the sheet with $count facts', (
        tester,
      ) async {
        await pumpFactOverview(tester, _facts.take(count).toList());
        expect(factsOpen, findsOneWidget);
        await tester.ensureVisible(factsOpen);
        await tester.pumpAndSettle();
        await tester.tap(factsOpen);
        await tester.pumpAndSettle();
        expect(factsSheetTitle, findsOneWidget);
        Navigator.of(tester.element(factsSheetTitle)).pop();
        await tester.pumpAndSettle();
        expect(_card(0), findsOneWidget);
      });
    }

    for (final hasCursor in [true, false]) {
      testWidgets(
        'visibility and unread badges belong to each fact ${hasCursor ? 'with' : 'without'} a read cursor',
        (
          tester,
        ) async {
          final seenAt = kBeaconViewHarnessNow.subtract(
            const Duration(hours: 12),
          );
          await pumpFactOverview(
            tester,
            [
              carouselFact(
                0,
                pinnedBy: 'someone-else',
                visibility: BeaconFactCardVisibilityBits.room,
              ).copyWith(
                createdAt: seenAt.subtract(const Duration(days: 1)),
                updatedAt: kBeaconViewHarnessNow,
              ),
              carouselFact(1).copyWith(
                updatedAt: kBeaconViewHarnessNow.subtract(
                  const Duration(minutes: 1),
                ),
              ),
              carouselFact(2, pinnedBy: 'someone-else'),
              carouselFact(
                3,
                pinnedBy: 'someone-else',
              ).copyWith(updatedAt: seenAt),
            ],
            size: carouselDesktop,
            seenAt: hasCursor ? seenAt : null,
          );
          await revealCarousel(tester);
          for (final i in [0, 1, 3, 2]) {
            final card = _card(i);
            await tester.scrollUntilVisible(
              card,
              72,
              scrollable: horizontalFacts,
            );
            await tester.pumpAndSettle();
            _expectFullyVisible(tester, card);
            final mark = insideFactSurface(
              card,
              find.byType(RoomPinnedFactVisibilityMark),
            );
            expect(mark, findsOneWidget);
            expect(
              insideFactSurface(
                mark,
                find.text(
                  i == 0
                      ? factL10n.beaconRoomFactCardVisibilityChat
                      : factL10n.beaconRoomFactCardVisibilityPublic,
                  findRichText: true,
                ),
              ),
              findsOneWidget,
            );
            expect(
              insideFactSurface(
                card,
                find.text(
                  factL10n.beaconPinnedFactNewBadge,
                  findRichText: true,
                ),
              ),
              hasCursor && i == 0 ? findsOneWidget : findsNothing,
            );
          }
          expect(
            inOverviewBody(
              find.text(factL10n.beaconYouNewCount(1), findRichText: true),
            ),
            findsNothing,
          );
        },
      );
    }

    for (final part in ['thumbnail', 'file mark', 'URL']) {
      testWidgets(
        'tapping a compact card $part opens the fact, not the attachment or link',
        (
          tester,
        ) async {
          final links = _LinkRecorder();
          final downloads = _DownloadRecorder();
          const link = 'https://example.com/gate';
          final fact = carouselFact(
            0,
            text: part == 'URL' ? link : null,
            attachments: [
              if (part == 'thumbnail')
                const RoomMessageAttachment(
                  id: 'photo',
                  kind: BeaconRoomMessageAttachmentKind.image,
                  position: 0,
                  mime: 'image/png',
                  sizeBytes: 64,
                  imageId: 'gate-photo',
                  imageAuthorId: kBeaconViewHarnessAuthorId,
                ),
              if (part == 'file mark')
                const RoomMessageAttachment(
                  id: 'file',
                  kind: BeaconRoomMessageAttachmentKind.file,
                  position: 0,
                  mime: 'application/pdf',
                  sizeBytes: 64,
                  fileName: 'gate.pdf',
                ),
            ],
          );
          await pumpFactOverview(
            tester,
            [fact],
            roomRepo: downloads,
            registerFakes: () {
              GetIt.I.registerSingleton<PlatformRepositoryPort>(links);
              addTearDown(() => GetIt.I.unregister<PlatformRepositoryPort>());
              if (!GetIt.I.isRegistered<Logger>()) {
                GetIt.I.registerSingleton<Logger>(
                  Logger('Attachment tap test'),
                );
                addTearDown(() => GetIt.I.unregister<Logger>());
              }
            },
          );
          final card = factCardWithText(_overview, fact.factText);
          expect(card, findsOneWidget);
          await tester.ensureVisible(card);
          await tester.pumpAndSettle();
          final target = insideFactSurface(card, switch (part) {
            'thumbnail' => find.byType(TenturaPhoto),
            'file mark' => find.byIcon(Icons.insert_drive_file_outlined),
            _ => find.byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText() == link,
            ),
          });
          expect(target, findsOneWidget);
          if (part == 'URL') {
            final paragraph = tester.renderObject<RenderParagraph>(target);
            final boxes = paragraph.getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 1),
            );
            await tester.tapAt(
              paragraph.localToGlobal(boxes.first.toRect().center),
            );
          } else {
            await tester.tap(target);
          }
          await tester.pumpAndSettle();
          expect(links.launches, isEmpty);
          expect(downloads.requests, isEmpty);
          expect(find.byType(TenturaFullscreenImageViewer), findsNothing);
          expect(
            find.text(factL10n.beaconRoomAttachmentOpenFailed),
            findsNothing,
          );
          expectCardInFactsSheet(tester, fact.factText);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'the wheel scrolls facts horizontally and the Overview vertically',
      (tester) async {
        await pumpFactOverview(
          tester,
          _facts,
          description: List.filled(80, 'More about this Request.').join('\n'),
        );
        await revealCarousel(tester);
        // Expand About so a vertical wheel event has room to scroll even
        // when the status block and carousel fit above the fold.
        final more = insideFactSurface(
          overviewDescription,
          find.text(factL10n.beaconHudEssenceMore),
        );
        await tester.scrollUntilVisible(
          more,
          100,
          scrollable: overviewScrollable,
        );
        await tester.tap(more);
        await tester.pumpAndSettle();
        await revealCarousel(tester);
        final horizontal = scrollPosition(tester, horizontalFacts);
        final page = scrollPosition(tester, overviewScrollable);
        expect(page.extentAfter, greaterThan(90));
        final pointer = tester.getCenter(horizontalFacts);
        Future<void> wheel(Offset delta) async {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: pointer,
              scrollDelta: delta,
            ),
          );
          await tester.pumpAndSettle();
        }

        final x0 = horizontal.pixels;
        final y0 = page.pixels;
        await wheel(const Offset(90, 0));
        expect(horizontal.pixels, greaterThan(x0));
        expect(page.pixels, y0);
        final x1 = horizontal.pixels;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await wheel(const Offset(0, 90));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        expect(horizontal.pixels, greaterThan(x1));
        expect(page.pixels, y0);
        final x2 = horizontal.pixels;
        await wheel(const Offset(0, 90));
        expect(horizontal.pixels, x2);
        expect(page.pixels, greaterThan(y0));
      },
    );

    testWidgets(
      'Tab visits each fact once in both directions and Enter opens the focused fact',
      (
        tester,
      ) async {
        await pumpFactOverview(tester, _facts, platform: TargetPlatform.macOS);
        await revealCarousel(tester);
        for (var i = 0; i < 40 && _focusedCard() == null; i++) {
          await _tab(tester);
        }
        for (var index = 0; index < _count; index++) {
          if (index > 0) await _tab(tester);
          expect(_focusedCard()?.fact.factText, factText(index));
          _expectFullyVisible(tester, _card(index));
        }
        await _tab(tester);
        final next = FocusManager.instance.primaryFocus;
        expect(next, isNotNull);
        expect(next, isNot(isA<FocusScopeNode>()));
        final carousel = tester.element(horizontalFacts);
        var stillInsideCarousel = next!.context == carousel;
        next.context!.visitAncestorElements((element) {
          stillInsideCarousel |= element == carousel;
          return !stillInsideCarousel;
        });
        expect(stillInsideCarousel, isFalse);
        expect(_focusedCard(), isNull);
        for (var index = _count - 1; index >= 0; index--) {
          await _tab(tester, reverse: true);
          expect(_focusedCard()?.fact.factText, factText(index));
          _expectFullyVisible(tester, _card(index));
        }
        // Use a card that would be below the fold if Enter always opened at the top.
        for (var index = 1; index < _count; index++) {
          await _tab(tester);
        }
        expect(_focusedCard()?.fact.factText, factText(_count - 1));
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expectCardInFactsSheet(tester, factText(_count - 1));
      },
    );
  });
}
