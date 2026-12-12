import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/presenter/beacon_phase_presenter.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../support/beacon_card_shell_fixture.dart';

const _metadataFixtureLineHeight = 1.15;

class _TestProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

void main() {
  group('BeaconCardShell visual states', () {
    for (final (label, size) in [
      ('phone', const Size(390, 844)),
      ('desktop', const Size(1440, 900)),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'paints a borderless rounded card on $label in ${brightness.name}',
          (
            tester,
          ) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(tester.view.resetPhysicalSize);
            await mountCardShell(tester, brightness: brightness);

            final surface = tester.widget<Material>(requestSurface);
            final tokens = tester.element(requestSurface).tt;
            expect(surface.color, tokens.card);
            expect(
              surface.shape,
              isA<RoundedRectangleBorder>()
                  .having((shape) => shape.side, 'border', BorderSide.none)
                  .having(
                    (shape) => shape.borderRadius.resolve(TextDirection.ltr),
                    'corners',
                    BorderRadius.circular(TenturaRadii.card),
                  ),
            );
          },
        );

        testWidgets(
          'attention pairs its fill and text on $label in ${brightness.name}',
          (
            tester,
          ) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(tester.view.resetPhysicalSize);
            await mountCardShell(
              tester,
              brightness: brightness,
              attention: true,
            );

            final tokens = tester.element(requestSurface).tt;
            expect(
              tester.widget<Material>(requestSurface).color,
              tokens.attentionContainer,
            );
            final text = tester.renderObject<RenderParagraph>(
              find.text('Help plant the garden'),
            );
            expect(text.text.style?.color, tokens.onAttentionContainer);
          },
        );
      }
    }

    for (final brightness in Brightness.values) {
      testWidgets('muting preserves the ${brightness.name} card surface', (
        tester,
      ) async {
        await mountCardShell(tester, brightness: brightness);
        final regular = tester.widget<Material>(requestSurface).color;
        await mountCardShell(tester, brightness: brightness, muted: true);
        final muted = tester.widget<Material>(requestSurface).color;
        final tokens = tester.element(requestSurface).tt;
        expect([regular, muted], [tokens.card, tokens.card]);
      });
    }

    for (final direction in TextDirection.values) {
      testWidgets(
        'insets the body and footer as a group in ${direction.name}',
        (tester) async {
          await mountCardShell(tester, direction: direction);
          final surface = tester.getRect(requestSurface);
          final body = tester.getRect(requestBody);
          final footer = tester.getRect(requestFooter);
          final left = body.left - surface.left;
          final right = surface.right - body.right;
          final ltr = direction == TextDirection.ltr;
          final insets = EdgeInsetsDirectional.fromSTEB(
            ltr ? left : right,
            body.top - surface.top,
            ltr ? right : left,
            surface.bottom - footer.bottom,
          );
          final expected = tester.element(requestSurface).tt.cardPadding;
          expect(expected, const EdgeInsets.all(16));
          expect(insets.resolve(direction), expected);
        },
      );
    }

    testWidgets(
      'hovering the body tints the whole card including the footer once',
      (
        tester,
      ) async {
        await mountCardShell(tester, onTap: () {});
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await tester.pumpAndSettle();
        final resting = cardFills(tester);

        await mouse.moveTo(tester.getCenter(requestBody));
        await tester.pumpAndSettle();
        expectWholeCardLayer(
          stateLayerRects(tester, resting),
          surface: tester.getRect(requestSurface),
          footer: tester.getRect(requestFooter),
        );
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(stateLayerRects(tester, resting), isEmpty);
      },
    );
  });

  test(
    'beaconCardUpdatedLineTextStyle uses readable secondary color in dark',
    () {
      final theme = TenturaTheme.dark();
      final scheme = theme.colorScheme;
      final tt = theme.extension<TenturaTokens>()!;
      final style = beaconCardUpdatedLineTextStyle(theme);

      expect(style.color, scheme.onSurface.withValues(alpha: 0.72));
      expect(style.color, isNot(tt.textMuted));
    },
  );

  testWidgets('BeaconCardShell body tap invokes onTap', (tester) async {
    var tapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: BeaconCardShell(
                  onTap: () => tapped = true,
                  child: const Text('Tap me'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tap me'));
    await tester.pumpAndSettle();

    expect(tapped, isTrue);
  });

  testWidgets(
    'compact header uses 40px identity and title max two lines at 360px',
    (
      tester,
    ) async {
      final beacon = Beacon.empty.copyWith(
        createdAt: DateTime(2025),
        updatedAt: DateTime(2025, 4, 18, 17, 6),
        id: 'b1',
        title:
            '"Sweet spot": разгребаем завалы и длинный хвост чтобы title занял две строки',
        context: 'General',
        author: const Profile(id: 'a1', displayName: 'Fionna Campbell'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 800)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: BeaconCardShell(
                    child: BeaconCardHeaderRow(
                      beacon: beacon,
                      menu: const SizedBox(
                        width: 32,
                        height: 40,
                        child: Placeholder(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final box = tester.getSize(find.byType(BeaconIdentityTile));
      expect(box.width, 40);
      expect(box.height, 40);

      final titleFinder = find.textContaining(
        '"Sweet spot"',
        findRichText: true,
      );
      expect(titleFinder, findsOneWidget);
      final renderObject = tester.renderObject<RenderParagraph>(titleFinder);
      expect(renderObject.size.height <= 50, isTrue);
    },
  );

  testWidgets('header status subtitle wraps when card is narrow', (
    tester,
  ) async {
    const phaseStatus = BeaconPhaseStatusPresentation(
      slot1: 'Согласование',
      slot2: 'акт. сегодня · ещё одна длинная часть статуса',
      slot1Tone: TenturaTone.info,
      slot2Tone: TenturaTone.good,
    );
    final beacon = Beacon.empty.copyWith(
      createdAt: DateTime(2025),
      updatedAt: DateTime(2025),
      id: 'b-status-wrap',
      title: 'Title',
      author: const Profile(id: 'a1', displayName: 'Alice'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                child: BeaconCardHeaderRow(
                  beacon: beacon,
                  titleMaxLines: 1,
                  phaseStatus: phaseStatus,
                  menu: const SizedBox(
                    width: 32,
                    height: 40,
                    child: Placeholder(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final statusFinder = find.textContaining('Согласование');
    expect(statusFinder, findsOneWidget);
    final statusRender = tester.renderObject<RenderParagraph>(statusFinder);
    expect(statusRender.maxLines, isNull);
    expect(statusRender.size.height > 20, isTrue);
  });

  testWidgets('header shows one-line title and status subtitle', (
    tester,
  ) async {
    const status = 'Needs more help';
    const phaseStatus = BeaconPhaseStatusPresentation(
      slot1: status,
      slot1Tone: TenturaTone.warn,
    );
    final beacon = Beacon.empty.copyWith(
      createdAt: DateTime(2025),
      updatedAt: DateTime(2025),
      id: 'b-status',
      title: 'One line beacon title for header alignment',
      author: const Profile(id: 'a1', displayName: 'Alice'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: BeaconCardHeaderRow(
                  beacon: beacon,
                  titleMaxLines: 1,
                  phaseStatus: phaseStatus,
                  menu: const SizedBox(
                    width: 32,
                    height: 40,
                    child: Placeholder(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final titleFinder = find.textContaining('One line beacon title');
    final titleRender = tester.renderObject<RenderParagraph>(titleFinder);
    expect(titleRender.maxLines, 1);
    expect(find.text(status), findsOneWidget);
  });

  testWidgets('header tolerates very narrow split-pane constraints', (
    tester,
  ) async {
    final beacon = Beacon.empty.copyWith(
      createdAt: DateTime(2025),
      updatedAt: DateTime(2025),
      id: 'b-narrow-header',
      title: 'Narrow constrained beacon title',
      author: const Profile(id: 'a1', displayName: 'Alice'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(900, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 31,
                child: BeaconCardHeaderRow(
                  beacon: beacon,
                  menu: const SizedBox(
                    width: 32,
                    height: 40,
                    child: Placeholder(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('metadata block aligns updated line with author name column', (
    tester,
  ) async {
    const name = 'Fionna Campbell';
    const category = 'General';
    const updatedLine = 'Updated 2025-04-18 17:06';

    final profileCubit = _TestProfileCubit();

    await tester.pumpWidget(
      BlocProvider<ProfileCubit>.value(
        value: profileCubit,
        child: MaterialApp(
          theme: TenturaTheme.light(),
          home: const MediaQuery(
            data: MediaQueryData(size: Size(360, 800)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: BeaconCardMetadataBlock(
                    author: Profile(id: 'a1', displayName: name),
                    name: name,
                    nameStyle: TextStyle(
                      color: Color(0xFF111111),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                    baseStyle: TextStyle(
                      color: Color(0xFF666666),
                      fontSize: 11,
                      height: _metadataFixtureLineHeight,
                      fontWeight: FontWeight.w400,
                    ),
                    updatedLineStyle: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11,
                      height: _metadataFixtureLineHeight,
                      fontWeight: FontWeight.w400,
                    ),
                    category: category,
                    updatedLine: updatedLine,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final nameFinder = find.textContaining(name, findRichText: true);
    expect(nameFinder, findsOneWidget);
    final updatedFinder = find.text(updatedLine);
    expect(updatedFinder, findsOneWidget);

    final nameLeft = tester.getRect(nameFinder).left;
    final updatedLeft = tester.getRect(updatedFinder).left;
    expect(
      (nameLeft - updatedLeft).abs() < 0.01,
      isTrue,
      reason: 'author and updated should share the same left edge',
    );
  });

  testWidgets('metadata block tolerates very narrow split-pane constraints', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: const MediaQuery(
          data: MediaQueryData(size: Size(900, 800)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 31,
                child: BeaconCardMetadataBlock(
                  author: Profile(id: 'a1', displayName: 'Alice'),
                  name: 'Alice',
                  nameStyle: TextStyle(
                    color: Color(0xFF111111),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  baseStyle: TextStyle(
                    color: Color(0xFF666666),
                    fontSize: 11,
                    height: _metadataFixtureLineHeight,
                    fontWeight: FontWeight.w400,
                  ),
                  updatedLineStyle: TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 11,
                    height: _metadataFixtureLineHeight,
                    fontWeight: FontWeight.w400,
                  ),
                  category: 'General',
                  updatedLine: 'Updated 2025-04-18 17:06',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
