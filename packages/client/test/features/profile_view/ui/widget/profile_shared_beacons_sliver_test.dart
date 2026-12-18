import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_shared_beacons_sliver.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/consts.dart' show kPathBeaconInvolvedAll;
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import '../../../../support/phone_surface.dart';
import '../../../../support/profile_shared_requests_wire.dart';
import '../../../../support/semantic_color_test_theme.dart';
import '../../../../ui/effect/fake_ui_effect_port.dart';

void main() {
  testWidgets(
    'shared profile Requests show working together before forwarded Requests',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final cubit = await loadSharedRequests(tester, togetherCount: 1);
      await pumpSemanticColorSurface(
        tester,
        TenturaTheme.light(),
        BlocProvider.value(
          value: cubit,
          child: const CustomScrollView(
            slivers: [ProfileSharedBeaconsSliver()],
          ),
        ),
      );
      expect(find.text(sharedForwardedTitle), findsOneWidget);
      expect(find.text(sharedTogetherTitle), findsOneWidget);
      final l10n = lookupL10n(const Locale('ru'));
      for (final label in [
        l10n.profileSharedBeaconsForwardedSection,
        l10n.profileSharedBeaconsCoHelpOfferedSection,
      ]) {
        final title = _heading(label);
        final sliver = find.byType(ProfileSharedBeaconsSliver);
        final heading = find.descendant(
          of: sliver,
          matching: find.byType(TenturaSectionHeader),
        );
        expect(find.descendant(of: heading, matching: title), findsOneWidget);
        await tester.ensureVisible(title);
        await tester.pump();
        expect(
          tester
              .getSemantics(title)
              .getSemanticsData()
              .flagsCollection
              .isHeader,
          isTrue,
        );
      }
      expect(
        tester
            .getTopLeft(_heading(l10n.profileSharedBeaconsCoHelpOfferedSection))
            .dy,
        lessThan(
          tester
              .getTopLeft(_heading(l10n.profileSharedBeaconsForwardedSection))
              .dy,
        ),
      );
    },
  );

  for (final count in [3, 5]) {
    testWidgets(
      'shared Request preview navigation with $count entries per section',
      (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final cubit = await loadSharedRequests(
          tester,
          forwardedCount: count,
          togetherCount: count,
        );
        final effects = FakeUiEffectPort();
        final screen = _RecordingScreenCubit(effects);
        addTearDown(screen.close);
        await _pumpShared(tester, cubit, screen: screen);
        final seeAll = find.text('See all', skipOffstage: false);
        if (count > 3) {
          expect(seeAll, findsWidgets);
        } else {
          expect(seeAll, findsNothing);
        }
        for (final section in [sharedTogetherTitle, sharedForwardedTitle]) {
          final shown = Iterable<int>.generate(count).where((i) {
            return find
                .ancestor(
                  of: find.text(sharedTitleAt(section, i), skipOffstage: false),
                  matching: find.byType(BeaconCardShell, skipOffstage: false),
                )
                .evaluate()
                .isNotEmpty;
          });
          expect(shown, hasLength(3), reason: 'preview size for $section');
        }
        expect(
          find.byType(BeaconCardShell, skipOffstage: false),
          findsNWidgets(6),
        );
        if (count > 3) {
          await tester.ensureVisible(seeAll.first);
          await tester.pumpAndSettle();
          await tester.tap(seeAll.first);
          expect(screen.involvedProfileIds, [sharedTargetId]);
          expect(effects.emitted, [
            isA<NavigatePush>().having(
              (effect) => effect.path,
              'path',
              '$kPathBeaconInvolvedAll/$sharedTargetId',
            ),
          ]);
        }
      },
    );
  }

  testWidgets('a shared Request displays lifecycle and reaction on one line', (
    tester,
  ) async {
    final cubit = await loadSharedRequests(tester);
    await _pumpShared(tester, cubit);
    final l10n = lookupL10n(const Locale('en'));
    final card = find.byType(BeaconCardShell);
    expect(card, findsOneWidget);
    // Match by name so this regression check still compiles once the widget
    // is deleted, but catches any card that still builds the legacy pill.
    expect(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == 'BeaconCardPill',
          description: 'legacy lifecycle pill',
        ),
      ),
      findsNothing,
    );
    final meta = find.descendant(of: card, matching: _helpMeta(l10n));
    expect(meta, findsOneWidget);
    expect(tester.widget<Text>(meta).maxLines, 1);
    expect(
      find.descendant(
        of: card,
        matching: find.textContaining(
          RegExp(
            '^${RegExp.escape(l10n.beaconsFilterActive)}\$',
            caseSensitive: false,
          ),
          findRichText: true,
        ),
      ),
      findsNothing,
      reason: 'the lifecycle is not repeated as a separate status pill',
    );
  });

  testWidgets('a forward note is an inset quote limited to two lines', (
    tester,
  ) async {
    const note =
        'Please bring a ladder and leave it at the back entrance. '
        'If nobody is there, call before carrying it up the stairs.';
    final cubit = await loadSharedRequests(tester, note: note);
    await _pumpShared(tester, cubit);
    expect(find.text(note), findsOneWidget);
    final quote = find.descendant(
      of: find.byType(TenturaInsetBox),
      matching: find.text(note),
    );
    expect(quote, findsOneWidget);
    expect(tester.widget<Text>(quote).maxLines, 2);
  });

  for (final (forwarded, together) in [(0, 1), (1, 0), (0, 0)]) {
    testWidgets(
      'shared Request sections omit empty previews ($forwarded forwarded, $together together)',
      (
        tester,
      ) async {
        final cubit = await loadSharedRequests(
          tester,
          forwardedCount: forwarded,
          togetherCount: together,
        );
        await _pumpShared(tester, cubit);
        final l10n = lookupL10n(const Locale('en'));
        expect(
          _heading(l10n.profileSharedBeaconsForwardedSection),
          findsNWidgets(forwarded),
        );
        expect(
          _heading(l10n.profileSharedBeaconsCoHelpOfferedSection),
          findsNWidgets(together),
        );
        expect(
          find.byType(BeaconCardShell),
          findsNWidgets(forwarded + together),
        );
        if (forwarded > 0) {
          expect(find.text(sharedForwardedTitle), findsOneWidget);
        }
        if (together > 0) {
          expect(find.text(sharedTogetherTitle), findsOneWidget);
        }
      },
    );
  }

  group('Semantic colors', () {
    testWidgets('keep a shared Request’s help-offered icon and label green', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final cubit = await loadSharedRequests(tester);

      final l10n = lookupL10n(const Locale('ru'));
      for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
        final remapped = withRemappedSemanticColors(theme).copyWith(
          extensions: [
            ...theme.extensions.values.where(
              (value) => value is! TenturaTokens,
            ),
            theme.extension<TenturaTokens>()!.copyWith(good: Colors.teal),
          ],
        );
        for (final variant in [theme, remapped]) {
          await pumpSemanticColorSurface(
            tester,
            variant,
            BlocProvider.value(
              value: cubit,
              child: const CustomScrollView(
                slivers: [ProfileSharedBeaconsSliver()],
              ),
            ),
          );
          expect(find.text(sharedForwardedTitle), findsOneWidget);
          final label = _helpMeta(l10n);
          final marker = find.byIcon(Icons.check_circle_outline);
          expect(label, findsOneWidget);
          expect(marker, findsOneWidget);
          final context = tester.element(label);
          final tertiary = Theme.of(context).colorScheme.tertiary;
          final iconColor = tester.widget<Icon>(marker).color;
          final labelColor = _reactionColor(
            tester.widget<Text>(label),
            l10n.forwardReactionHelpOffered,
          );
          expect(iconColor, context.tt.good);
          expect(labelColor, context.tt.good);
          expect(iconColor, isNot(tertiary));
          expect(labelColor, isNot(tertiary));
          expect(tester.takeException(), isNull);
        }
      }

      expectNoSemanticColorSentinel(find.byType(ProfileSharedBeaconsSliver));
    });
  });
}

Finder _heading(String label) => find.textContaining(
  RegExp('^${RegExp.escape(label)}\$', caseSensitive: false),
  findRichText: true,
);

Finder _helpMeta(L10n l10n) => find.byWidgetPredicate((widget) {
  if (widget is! Text) return false;
  final copy = (widget.data ?? widget.textSpan?.toPlainText() ?? '')
      .toLowerCase();
  return copy.contains(l10n.beaconsFilterActive.toLowerCase()) &&
      copy.contains(l10n.forwardReactionHelpOffered.toLowerCase());
});

Color? _reactionColor(Text line, String label) {
  Color? color;
  line.textSpan?.visitChildren((span) {
    if (span is TextSpan &&
        (span.text ?? '').toLowerCase().contains(label.toLowerCase())) {
      color = span.style?.color;
      return false;
    }
    return true;
  });
  return color ?? line.textSpan?.style?.color ?? line.style?.color;
}

Future<void> _pumpShared(
  WidgetTester tester,
  ProfileSharedBeaconsCubit cubit, {
  ScreenCubit? screen,
}) async {
  final scroll = BlocProvider.value(
    value: cubit,
    child: const CustomScrollView(slivers: [ProfileSharedBeaconsSliver()]),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: screen == null
              ? scroll
              : BlocProvider.value(value: screen, child: scroll),
        ),
      ),
    ),
  );
  expect(tester.takeException(), isNull);
}

class _RecordingScreenCubit extends ScreenCubit {
  _RecordingScreenCubit(super.effects);

  final involvedProfileIds = <String>[];

  @override
  void showInvolvedBeaconsOf(String id) {
    involvedProfileIds.add(id);
    super.showInvolvedBeaconsOf(id);
  }
}
