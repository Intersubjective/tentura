import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_overflow_group.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/floating_field_test_harness.dart';

List<Object> _pillAppearance(WidgetTester tester, Finder chip) {
  final context = tester.element(chip);
  final label = tester
      .widget<Text>(find.descendant(of: chip, matching: find.byType(Text)))
      .data!;
  final size = tester.getSize(chip);
  expect(size, constellationOverflowChipSize(context, label));
  final surfaces = floatingSurfaces(floatingControlSurfaces(chip));
  final side = BorderSide(color: context.tt.photoHairline);
  final radius = BorderRadius.circular(size.height / 2);
  return [
    surfaces.map((s) => s.fill).contains(context.tt.card),
    surfaces
        .map((s) => s.outline)
        .any(
          (shape) => switch (shape) {
            StadiumBorder(side: final actual) => actual == side,
            (final Border border, final BorderRadius corners) =>
              border == Border.fromBorderSide(side) &&
                  corners.topLeft.x >= radius.topLeft.x &&
                  corners.topRight.x >= radius.topRight.x &&
                  corners.bottomLeft.x >= radius.bottomLeft.x &&
                  corners.bottomRight.x >= radius.bottomRight.x,
            _ => false,
          },
        ),
    surfaces.map((s) => s.shadows),
  ];
}

Matcher _pillMatcher(Brightness brightness) =>
    equals([true, true, paintsFloatingShadow(brightness)]);

void _expectPill(WidgetTester tester, Finder chip, Brightness brightness) =>
    expect(_pillAppearance(tester, chip), _pillMatcher(brightness));

void main() {
  group(floatingFieldTestGroup, () {
    for (final (locale, label, baseline) in [
      (const Locale('en'), 'Show fewer', 220.0),
      (const Locale('en'), 'Show fewer posts', 304.0),
      (const Locale('ru'), 'Свернуть посты', 276.0),
    ]) {
      testWidgets(
        'keeps the measured footprint for $label when painted as a floating pill',
        (tester) async {
          final cubit = await loadReferenceCubit();
          addTearDown(cubit.close);
          await pumpFloatingFieldControl(
            tester,
            BlocProvider.value(
              value: cubit,
              child: const ConstellationOverflowGroup(
                authorId: 'ego',
                authorName: 'Vadim',
                hiddenCount: 3,
              ),
            ),
            size: floatingFieldSurfaces.first,
            brightness: Brightness.light,
            locale: locale,
          );
          final chip = find.byKey(const Key('constellation.overflow.ego'));
          final context = tester.element(chip);
          final measured = constellationOverflowChipSize(context, label);
          // Sizes captured with TenturaTheme and the test runner's Ahem font.
          expect(measured, Size(baseline, 48));
          _expectPill(tester, chip, Brightness.light);
        },
      );
    }

    for (final brightness in Brightness.values) {
      for (final size in floatingFieldSurfaces) {
        testWidgets(
          'keeps the Show fewer action and the Post count in floating pills (${brightness.name}, ${size.width})',
          (tester) async {
            final cubit = await loadReferenceCubit();
            addTearDown(cubit.close);
            await pumpFloatingFieldControl(
              tester,
              BlocProvider.value(
                value: cubit,
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstellationOverflowGroup(
                      authorId: 'ego',
                      authorName: 'Vadim',
                      hiddenCount: 3,
                    ),
                    ConstellationPostOverflowChip(postId: 'p1', hiddenCount: 7),
                  ],
                ),
              ),
              size: size,
              brightness: brightness,
            );
            final group = find.byKey(const Key('constellation.overflow.ego'));
            final postCount = find.byKey(
              const Key('constellation.postOverflow.p1'),
            );
            await tester.tap(group);
            await tester.pumpAndSettle();
            expect(
              find.descendant(of: group, matching: find.text('Show fewer')),
              findsOneWidget,
            );
            final appearance = [
              _pillAppearance(tester, group),
              _pillAppearance(tester, postCount),
            ];
            expect(
              find.descendant(of: postCount, matching: find.text('+7')),
              findsOneWidget,
            );
            expect(cubit.isSatelliteOverflowExpanded('ego'), isTrue);
            await tester.tap(group);
            await tester.pumpAndSettle();
            expect(find.text('Show fewer'), findsNothing);
            expect(cubit.isSatelliteOverflowExpanded('ego'), isFalse);
            expect(appearance, everyElement(_pillMatcher(brightness)));
          },
        );
      }
    }
  });

  group('ConstellationOverflowGroup', () {
    testWidgets('chip size matches constellationOverflowChipSize helper',
        (tester) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 400)),
            child: TenturaResponsiveScope(
              child: BlocProvider.value(
                value: cubit,
                child: const ConstellationOverflowGroup(
                  authorId: 'ego',
                  authorName: 'Vadim',
                  hiddenCount: 3,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final chip = find.byWidgetPredicate(
        (widget) =>
            widget is SizedBox &&
            widget.key == const Key('constellation.overflow.ego'),
      );
      expect(chip, findsOneWidget);
      final sizedBox = tester.widget<SizedBox>(chip);
      final chipContext = tester.element(chip);
      final expected = constellationOverflowChipSize(
        chipContext,
        L10n.of(chipContext)!.constellationMoreRequests(3),
      );
      expect(sizedBox.width, closeTo(expected.width, 0.5));
      expect(sizedBox.height, closeTo(expected.height, 0.5));
    });

    testWidgets('expanded state shows fewer label and semantics', (tester) async {
      final cubit = await loadReferenceCubit();
      addTearDown(cubit.close);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 400)),
            child: TenturaResponsiveScope(
              child: BlocProvider.value(
                value: cubit,
                child: const ConstellationOverflowGroup(
                  authorId: 'ego',
                  authorName: 'Vadim',
                  hiddenCount: 3,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('constellation.overflow.ego')));
      await tester.pumpAndSettle();
      expect(cubit.isSatelliteOverflowExpanded('ego'), isTrue);
      expect(find.text('Show fewer'), findsOneWidget);
      final semantics = tester.getSemantics(find.byKey(
        const Key('constellation.overflow.ego'),
      ));
      expect(semantics.label, contains('Show fewer'));
      expect(semantics.label, contains('Vadim'));
    });
  });
}
