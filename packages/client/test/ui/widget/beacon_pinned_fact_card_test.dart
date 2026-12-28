import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart'
    show BeaconRoomMessageAttachmentKind;
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

import '../../features/beacon_view/beacon_view_screen_harness.dart';
import '../../features/beacon_view/pinned_facts_carousel_fixtures.dart';

class _FakePlatformRepository implements PlatformRepositoryPort {
  Uri? launchedUserLink;

  @override
  Future<String> getAppVersion() async => 'test';

  @override
  Future<String> getStringFromClipboard() async => '';

  @override
  Future<void> launchUri(Uri uri) async {}

  @override
  Future<void> launchUserLink(Uri uri) async {
    launchedUserLink = uri;
  }
}

BeaconFactCard _fact({
  required String id,
  String text = '',
  List<RoomMessageAttachment> attachments = const [],
}) => BeaconFactCard(
  id: id,
  beaconId: 'b1',
  factText: text,
  visibility: BeaconFactCardVisibilityBits.public,
  pinnedBy: 'u1',
  createdAt: DateTime.utc(2025),
  status: BeaconFactCardStatusBits.active,
  attachments: attachments,
);

RoomMessageAttachment _image(String id) => RoomMessageAttachment(
  id: id,
  kind: BeaconRoomMessageAttachmentKind.image,
  position: 0,
  mime: 'image/jpeg',
  sizeBytes: 1,
  imageId: 'img-$id',
  imageAuthorId: 'auth',
);

Widget _harness({
  required BeaconFactCard fact,
  bool isNew = false,
  TargetPlatform? platform,
  VoidCallback? onManage,
  bool showPointerManage = false,
}) {
  return MaterialApp(
    theme: TenturaTheme.light().copyWith(
      platform: platform ?? TargetPlatform.android,
    ),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('en'),
    home: TenturaResponsiveScope(
      child: Scaffold(
        body: Builder(
          builder: (context) => BeaconPinnedFactCard(
            fact: fact,
            l10n: L10n.of(context)!,
            isNew: isNew,
            onManage: onManage,
            showPointerManage: showPointerManage,
          ),
        ),
      ),
    ),
  );
}

void main() {
  late _FakePlatformRepository platform;

  setUp(() async {
    await GetIt.I.reset();
    platform = _FakePlatformRepository();
    GetIt.I.registerSingleton<PlatformRepositoryPort>(platform);
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  group('Overview previews compared with full fact cards', () {
    tearDown(unregisterBeaconViewHarnessGetIt);

    testWidgets(
      'the preview ellipsizes long text and leaves provenance, origin and manage to the sheet',
      (tester) async {
        final text = List.generate(40, (i) => 'Gate instruction $i').join('\n');
        final fact = carouselFact(0, text: text).copyWith(
          originBeaconKind: BeaconKind.request.value,
        );
        await pumpFactOverview(
          tester,
          [fact],
          size: carouselDesktop,
          platform: TargetPlatform.macOS,
        );
        final preview = carouselCards;
        expect(preview, findsOneWidget);
        await tester.ensureVisible(preview);
        await tester.pumpAndSettle();
        final provenance = find.textContaining(
          fact.pinnedByTitle,
          findRichText: true,
        );
        final origin = find.text(
          factL10n.beaconRoomFactOriginFromRequest,
          findRichText: true,
        );
        final manage = find.byTooltip(factL10n.beaconRoomFactManageSheetTitle);
        RenderParagraph paragraphIn(Finder card) =>
            tester.renderObject<RenderParagraph>(
              insideFactSurface(
                card,
                find.byWidgetPredicate(
                  (w) =>
                      w is RichText &&
                      w.text.toPlainText().startsWith('Gate instruction 0'),
                ),
              ),
            );
        final paragraph = paragraphIn(preview);
        expect(paragraph.maxLines, inInclusiveRange(1, 3));
        expect(paragraph.overflow, TextOverflow.ellipsis);
        expect(paragraph.didExceedMaxLines, isTrue);
        expect(
          paragraph.getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          ),
          isNotEmpty,
        );
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: tester.getCenter(preview));
        addTearDown(pointer.removePointer);
        await tester.pumpAndSettle();
        for (final detail in [
          provenance,
          origin,
          manage,
          find.byIcon(Icons.more_horiz),
        ]) {
          expect(insideFactSurface(preview, detail), findsNothing);
        }

        await tester.tap(preview);
        await tester.pumpAndSettle();
        expect(factsSheetTitle, findsOneWidget);
        final full = factCardWithText(factsSheet, text);
        final fullParagraph = paragraphIn(full);
        expect(fullParagraph.maxLines, 6);
        expect(fullParagraph.overflow, TextOverflow.ellipsis);
        expect(fullParagraph.didExceedMaxLines, isTrue);
        for (final detail in [provenance, origin, manage]) {
          expect(insideFactSurface(full, detail), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('each preview shows one thumbnail, a file mark, or neither', (
      tester,
    ) async {
      final facts = [
        carouselFact(0, attachments: [_image('front'), _image('back')]),
        carouselFact(
          1,
          attachments: const [
            RoomMessageAttachment(
              id: 'pdf',
              kind: BeaconRoomMessageAttachmentKind.file,
              position: 0,
              mime: 'application/pdf',
              sizeBytes: 64,
              fileName: 'gate.pdf',
            ),
          ],
        ),
        carouselFact(2),
      ];
      await pumpFactOverview(tester, facts, size: carouselDesktop);
      await revealCarousel(tester);
      for (final (index, fact) in facts.indexed) {
        final card = factCardWithText(
          find.byType(BeaconNowSurface),
          fact.factText,
        );
        expect(card, findsOneWidget);
        final photo = insideFactSurface(card, find.byType(TenturaPhoto));
        expect(photo, index == 0 ? findsOneWidget : findsNothing);
        expect(
          insideFactSurface(
            card,
            find.byIcon(Icons.insert_drive_file_outlined),
          ),
          index == 1 ? findsOneWidget : findsNothing,
        );
        if (index == 0) {
          final thumbnail = tester.getSize(photo);
          final preview = tester.getSize(card);
          expect(thumbnail.width, lessThan(preview.width));
          expect(thumbnail.height, lessThan(preview.height));
        }
      }
    });
  });

  testWidgets('fact text link opens URL', (tester) async {
    await tester.pumpWidget(
      _harness(
        fact: _fact(
          id: 'f1',
          text: 'Check https://example.com for details.',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SelectableText), findsNothing);

    final richTextFinder = find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().contains('https://'),
    );
    final richText = tester.widget<RichText>(richTextFinder);
    final renderParagraph =
        tester.element(richTextFinder).renderObject! as RenderParagraph;
    final text = richText.text.toPlainText();
    final linkStart = text.indexOf('https://');
    final boxes = renderParagraph.getBoxesForSelection(
      TextSelection(baseOffset: linkStart, extentOffset: linkStart + 1),
    );
    final point = renderParagraph.localToGlobal(boxes.first.toRect().center);

    await tester.tapAt(point);
    await tester.pumpAndSettle();

    expect(platform.launchedUserLink, Uri.parse('https://example.com'));
  });

  testWidgets('plain fact text still renders', (tester) async {
    await tester.pumpWidget(
      _harness(
        fact: _fact(id: 'f1', text: 'No links in this one.'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('No links in this one'), findsOneWidget);
  });

  testWidgets('public fact card shows visibility mark', (tester) async {
    await tester.pumpWidget(
      _harness(
        fact: _fact(id: 'f1', text: 'Public pinned fact'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Public'), findsOneWidget);
    expect(find.byIcon(Icons.public_outlined), findsOneWidget);
  });

  testWidgets('new badge renders without RoomCubit', (tester) async {
    await tester.pumpWidget(
      _harness(
        fact: _fact(id: 'f1', text: 'Fresh fact'),
        isNew: true,
      ),
    );
    await tester.pumpAndSettle();

    final l10n = await L10n.delegate.load(const Locale('en'));
    expect(find.text(l10n.beaconPinnedFactNewBadge), findsOneWidget);
  });

  testWidgets('multi-image fact shows both previews at once', (tester) async {
    await tester.pumpWidget(
      _harness(
        fact: _fact(
          id: 'f1',
          attachments: [_image('a'), _image('b')],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TenturaPhoto), findsNWidgets(2));
    expect(find.byType(PageView), findsNothing);
  });

  testWidgets('the second fact preview opens the second fullscreen photo', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        fact: _fact(
          id: 'f1',
          attachments: [_image('a'), _image('b')],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TenturaPhoto), findsNWidgets(2));
    expect(find.byType(PageView), findsNothing);

    await tester.tapAt(tester.getCenter(find.byType(TenturaPhoto).last));
    await tester.pumpAndSettle();

    expect(find.byType(TenturaFullscreenImageViewer), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets('macOS theme wraps fact text in SelectionArea', (tester) async {
    await tester.pumpWidget(
      _harness(
        fact: _fact(id: 'f1', text: 'Gate code is 4821'),
        platform: TargetPlatform.macOS,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(SelectionArea), findsOneWidget);
  });

  Future<void> hoverCard(WidgetTester tester) async {
    final center = tester.getCenter(find.byType(BeaconPinnedFactCard));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: center);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(center);
    await tester.pumpAndSettle();
  }

  testWidgets('hover more is hidden until pointer hover', (tester) async {
    final l10n = await L10n.delegate.load(const Locale('en'));
    var manages = 0;
    await tester.pumpWidget(
      _harness(
        fact: _fact(id: 'f1', text: 'Hover me'),
        onManage: () => manages++,
        showPointerManage: true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip(l10n.beaconRoomFactManageSheetTitle), findsNothing);

    await hoverCard(tester);

    expect(find.byTooltip(l10n.beaconRoomFactManageSheetTitle), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.beaconRoomFactManageSheetTitle));
    expect(manages, 1);
  });

  testWidgets('hover more stays hidden without showPointerManage', (
    tester,
  ) async {
    final l10n = await L10n.delegate.load(const Locale('en'));
    await tester.pumpWidget(
      _harness(
        fact: _fact(id: 'f1', text: 'Viewer fact'),
        onManage: () {},
      ),
    );
    await tester.pumpAndSettle();
    await hoverCard(tester);

    expect(find.byTooltip(l10n.beaconRoomFactManageSheetTitle), findsNothing);
  });

  testWidgets('long-press still manages without hover', (tester) async {
    var manages = 0;
    await tester.pumpWidget(
      _harness(
        fact: _fact(id: 'f1', text: 'Press me'),
        onManage: () => manages++,
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.byType(BeaconPinnedFactCard));
    await tester.pumpAndSettle();
    expect(manages, 1);
  });
}
