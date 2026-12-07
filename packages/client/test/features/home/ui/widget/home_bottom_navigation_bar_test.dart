import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_nav_destinations.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../my_work/my_work_test_support.dart';

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

Future<void> _pump(WidgetTester tester, ThemeData theme) async {
  tester.view
    ..physicalSize = const Size(375, 667)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final attention = HomeAttentionCubit(
    buildStubAttentionCase(),
    _Accounts(),
    Logger('bottom-navigation-test'),
  );
  addTearDown(attention.close);

  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: const Locale('en'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: BlocProvider.value(
        value: attention,
        child: Builder(
          builder: (context) => Scaffold(
            bottomNavigationBar: HomeBottomNavigationBar(
              selectedIndex: 0,
              onDestinationSelected: (_) {},
              destinations: [
                for (final item in homeNavDestinations(L10n.of(context)!))
                  HomeNavDestination(
                    icon: item.icon,
                    selectedIcon: item.selectedIcon,
                    label: item.label,
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final (mode, theme) in [
    ('light', TenturaTheme.light()),
    ('dark', TenturaTheme.dark()),
  ]) {
    testWidgets(
      '$mode bottom navigation paints a flat divided surface and legible destinations',
      (
        tester,
      ) async {
        await _pump(tester, theme);

        final bar = find.byType(HomeBottomNavigationBar);
        final context = tester.element(bar);
        final tokens = context.tt;
        final scheme = theme.colorScheme;
        final l10n = L10n.of(context)!;
        Finder inside(Finder finder) =>
            find.descendant(of: bar, matching: finder);

        for (final icon in [
          Icons.work,
          Icons.forum_outlined,
          Icons.notifications_outlined,
          TenturaIcons.graph,
          Icons.people_outline,
        ]) {
          expect(inside(find.byIcon(icon)), findsOneWidget);
        }
        expect(inside(find.byIcon(Icons.work_outline)), findsNothing);

        final labelMedium = theme.textTheme.labelMedium!;
        for (final label in [
          l10n.myWork,
          l10n.activityTabConversations,
          l10n.inbox,
          l10n.constellationNavLabel,
          l10n.network,
        ]) {
          final style = tester
              .renderObject<RenderParagraph>(inside(find.text(label)))
              .text
              .style!;
          expect(
            (style.fontSize, style.height),
            (labelMedium.fontSize, labelMedium.height),
            reason: label,
          );
          expect(
            style.color,
            label == l10n.myWork ? scheme.onSurface : scheme.onSurfaceVariant,
            reason: label,
          );
          if (label == l10n.myWork) expect(style.fontWeight, FontWeight.w600);
        }

        final material = tester.widget<Material>(
          inside(find.byType(Material)).first,
        );
        final divider = inside(
          find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).border is Border,
          ),
        );
        expect(divider, findsOneWidget, reason: 'top divider around the bar');
        final border =
            (tester.widget<DecoratedBox>(divider).decoration as BoxDecoration)
                    .border!
                as Border;
        expect(
          (
            material.color,
            material.elevation,
            material.surfaceTintColor,
            border,
          ),
          (
            tokens.navSurface,
            0.0,
            Colors.transparent,
            Border(top: BorderSide(color: tokens.navDivider)),
          ),
        );
      },
    );

    testWidgets(
      '$mode bottom navigation paints a 56 by 32 selected indicator',
      (tester) async {
        await _pump(tester, theme);
        final bar = find.byType(HomeBottomNavigationBar);
        final center =
            tester.getCenter(find.byIcon(Icons.work)) - tester.getTopLeft(bar);
        expect(
          bar,
          paints..something((method, arguments) {
            if (method != #drawRRect) return false;
            final [shape as RRect, paint as Paint] = arguments;
            return (shape.outerRect.center - center).distance < 0.1 &&
                shape.outerRect.size == const Size(56, 32) &&
                // Paint stores color channels as 32-bit floats.
                paint.color.toARGB32() ==
                    theme.colorScheme.secondaryContainer.toARGB32();
          }),
          reason: 'a 56 × 32 secondaryContainer indicator behind Requests',
        );
      },
    );
  }
}
