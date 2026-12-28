import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/widget/info_tab.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/cover_choices.dart';
import '../../support/request_cover_harness.dart';
import '../../support/typography_expectations.dart' show loadBundledBodyFont;
import '../../ui/effect/fake_ui_effect_port.dart';
import 'copy_existing_action_test_support.dart' show settleEditor;
import 'fake_beacon_ports.dart';

ImagePicked _picked(String fileName) => ImagePicked(
  bytes: Uint8List.fromList(kTinyPng),
  fileName: fileName,
);

// Use the editor's cover panel, including its real photo picker actions. The
// panel is a separate route, so the viewport and scale must apply above it.
Future<void> _openPanel(
  WidgetTester tester,
  BeaconCreateCubit cubit, {
  double width = 800,
  double scale = 1,
}) async {
  GetIt.I.registerSingleton<Env>(const Env());
  addTearDown(() => GetIt.I.unregister<Env>());
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(width, 900);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: TenturaResponsiveScope(child: child!),
      ),
      home: Scaffold(
        body: BlocProvider<BeaconCreateCubit>.value(
          value: cubit,
          child: const Form(child: InfoTab(openImagesInitially: true)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('BeaconCover.Preview')), findsOneWidget);
}

void main() {
  late FakeBeaconImagePort images;
  late BeaconCreateCubit cubit;

  setUpAll(loadBundledBodyFont);

  setUp(() {
    images = FakeBeaconImagePort();
    cubit = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(images: images),
      effects: FakeUiEffectPort(),
    );
    addTearDown(cubit.close);
  });

  Finder photoButton() => find.byKey(const Key('BeaconCover.SourcePhoto'));

  group('the Request cover preview', () {
    const id = 'Bdraft000001';
    for (final (source, legacy) in [
      ('a blank Request', false),
      ('an old primary category', true),
    ]) {
      testWidgets('$source starts neutral and offers photo and icon actions', (
        tester,
      ) async {
        final server = CoverServer([
          if (legacy)
            coverRow(
              id: id,
              status: BeaconStatus.draft,
              legacy: true,
              symbolCover: true,
            ),
        ]);
        await withCoverEditor(tester, server, (router) async {
          await openEditor(
            tester,
            router,
            legacy ? BeaconCreateRoute(draftId: id) : BeaconCreateRoute(),
          );
          expect(await lookAtCover(tester), isNeutralCover(tester));
          expect(find.text('Request cover'), findsOneWidget);
          expect(photoButton(), findsOneWidget);
          expect(
            find.byKey(const Key('BeaconCover.SourceSymbol')),
            findsOneWidget,
          );
          expect(find.textContaining('Symbol ·'), findsNothing);
          await openCoverChoices(tester);
          expect(chosenCover(tester), isEmpty);
        });
      });
    }

    for (final (source, legacy) in [
      ('with no categories', false),
      ('with several old categories', true),
    ]) {
      testWidgets('shows the chosen icon and color $source', (tester) async {
        final server = CoverServer([
          coverRow(id: id, status: BeaconStatus.draft, legacy: legacy),
        ]);
        await withCoverEditor(tester, server, (router) async {
          await openEditor(tester, router, BeaconCreateRoute(draftId: id));
          await openCoverChoices(tester);
          await chooseCover(tester, 'Heart');
          await chooseCover(tester, 'Green');
          final heart = optionGlyph(tester, 'Heart');
          await finishCover(tester);
          final preview = await lookAtCover(tester);
          expect(preview.glyph, heart);
          expect(preview.fill, isTinted('Green'));
          expect(preview.photo, isFalse);
          expect(find.textContaining('Symbol ·'), findsNothing);
          await openCoverChoices(tester);
          expect(chosenCover(tester), {'Heart', 'Green'});
        });
      });
    }

    // Both old source preferences must resolve to what is actually visible.
    for (final (source, symbol) in [('photo', false), ('symbol', true)]) {
      for (final photo in [null, 'Iphoto000001']) {
        testWidgets(
          'a stored $source preference shows ${photo == null ? 'the saved icon and color without a photo' : 'the attached photo ahead of the icon and color'}',
          (tester) async {
            final server = CoverServer([
              coverRow(
                id: id,
                status: BeaconStatus.draft,
                legacy: true,
                symbolCover: symbol,
                icon: 'sun',
                color: 'yellow',
                photo: photo,
              ),
            ]);
            await withCoverEditor(tester, server, (router) async {
              await openEditor(tester, router, BeaconCreateRoute(draftId: id));
              await lookAtCover(tester);
              if (photo != null) await waitForPhoto(tester);
              final preview = coverLook(tester);
              await openCoverChoices(tester);
              expect(chosenCover(tester), {'Sun', 'Yellow'});
              final sun = optionGlyph(tester, 'Sun');
              if (photo == null) {
                expect(preview.glyph, sun);
                expect(preview.fill, isTinted('Yellow'));
              } else {
                expect(preview.photo, isTrue);
                await finishCover(tester);
                await lookAtCover(tester);
                final remove = coverPhotoRemoval();
                await tester.ensureVisible(remove);
                await tester.tap(remove);
                await settleEditor(tester);
                final fallback = await lookAtCover(tester);
                expect(fallback.glyph, sun);
                expect(fallback.fill, isTinted('Yellow'));
                expect(fallback.photo, isFalse);
              }
            });
          },
        );
      }
    }
  });

  testWidgets('picking a photo leaves the icon and color choices available', (
    tester,
  ) async {
    images.picked = [_picked('a.jpg')];
    await _openPanel(tester, cubit);

    await tester.tap(photoButton());
    await tester.pumpAndSettle();

    expect(cubit.state.images, hasLength(1));
    expect(cubit.state.coverKey, cubit.state.images.single.key);
    expect(cubit.state.coverSource, BeaconCoverSource.photo);
    await openCoverChoices(tester);
    expect(chosenCover(tester), isEmpty);
  });

  testWidgets('replacing the photo leaves the icon and color unset', (
    tester,
  ) async {
    images.picked = [_picked('a.jpg'), _picked('b.jpg')];
    await _openPanel(tester, cubit);

    await tester.tap(photoButton());
    await tester.pumpAndSettle();
    expect(cubit.state.images, hasLength(2));
    final firstCover = cubit.state.coverKey;

    images.picked = [_picked('c.jpg')];
    await tester.tap(photoButton());
    await tester.pumpAndSettle();

    expect(cubit.state.images, hasLength(3));
    expect(cubit.state.coverKey, isNot(firstCover));
    expect(cubit.state.coverSource, BeaconCoverSource.photo);
    await openCoverChoices(tester);
    expect(chosenCover(tester), isEmpty);
  });

  testWidgets(
    'tapping the preview picks a photo without selecting an icon or color',
    (tester) async {
      images.picked = [_picked('a.jpg')];
      await _openPanel(tester, cubit);

      await tester.tap(find.byKey(const Key('BeaconCover.Preview')));
      await tester.pumpAndSettle();

      expect(cubit.state.images, hasLength(1));
      expect(cubit.state.coverKey, cubit.state.images.single.key);
      expect(cubit.state.coverSource, BeaconCoverSource.photo);
      expect(find.text('Photo'), findsWidgets);
      expect(
        find.descendant(
          of: find.byKey(const Key('BeaconCover.Preview')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
      await openCoverChoices(tester);
      expect(chosenCover(tester), isEmpty);
    },
  );

  testWidgets(
    'at compact width and text scale 2.0 the cover opens the palette',
    (tester) async {
      await _openPanel(tester, cubit, width: 320, scale: 2);
      expect(tester.takeException(), isNull);
      expect(find.text('Request cover'), findsOneWidget);
      await openCoverChoices(tester);
      expect(chosenCover(tester), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the Request cover preview shows the photo over the chosen icon and color, and them '
    'again without it',
    (tester) async {
      await withCoverEditor(tester, CoverServer(), (router) async {
        await openEditor(tester, router, BeaconCreateRoute());
        await openCoverChoices(tester);
        await chooseCover(tester, 'Heart');
        await chooseCover(tester, 'Green');
        final drawn = coverLook(tester);
        final heart = optionGlyph(tester, 'Heart');
        final music = optionGlyph(tester, 'Music');
        expect(drawn.glyph, heart);
        await finishCover(tester);
        expect(await lookAtCover(tester), drawn);

        await tester.tap(photoButton());
        await settleEditor(tester);
        await waitForPhoto(tester);
        await openCoverChoices(tester);
        await chooseCover(tester, 'Music');
        await finishCover(tester);
        await lookAtCover(tester);
        await waitForPhoto(tester);

        final remove = coverPhotoRemoval();
        await tester.ensureVisible(remove);
        await tester.tap(remove);
        await settleEditor(tester);
        expect(await lookAtCover(tester), (
          glyph: music,
          fill: drawn.fill,
          photo: false,
        ));
      }, picks: [coverPhoto()]);
    },
  );
}
