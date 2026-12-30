import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/account_nav_bar_avatar.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_nav_destinations.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../rail_expectations.dart';

import '../../../my_work/my_work_test_support.dart';

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

Future<void> _pump(
  WidgetTester tester,
  ThemeData theme, {
  HomeTab selected = HomeTab.work,
  Locale locale = const Locale('en'),
  bool fieldDisk = false,
}) async {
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
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: BlocProvider.value(
        value: attention,
        child: Builder(
          builder: (context) => Scaffold(
            bottomNavigationBar: HomeBottomNavigationBar(
              selectedIndex: HomeTabSpec.forTab(selected).index,
              onDestinationSelected: (_) {},
              destinations: [
                for (final item in homeNavDestinations(L10n.of(context)!))
                  HomeNavDestination(
                    icon: item.icon,
                    selectedIcon: item.selectedIcon,
                    label: item.label,
                    commandChrome:
                        fieldDisk &&
                        item.label == L10n.of(context)!.constellationNavLabel,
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
  for (final selected in [HomeTab.work, HomeTab.constellation, HomeTab.me]) {
    testWidgets(
      'Profile navigation: a labeled Field disk fits Russian large text with $selected open',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(
          tester,
          TenturaTheme.light(),
          selected: selected,
          locale: const Locale('ru'),
          fieldDisk: true,
        );
        expect(tester.takeException(), isNull);
        final bar = find.byType(HomeBottomNavigationBar);
        Finder inBar(Finder finder) =>
            find.descendant(of: bar, matching: finder);
        final nav = tester.widget<HomeBottomNavigationBar>(bar);
        expect(nav.destinations.map((d) => d.label), [
          'Посты',
          'Запросы',
          'Поле',
          'Активность',
          'Профиль',
        ]);
        final avatar = inBar(find.byType(AccountNavBarAvatar));
        expect(avatar, findsOneWidget);
        final profileButton = find
            .ancestor(
              of: inBar(find.text('Профиль')),
              matching: find.bySubtype<InkResponse>(),
            )
            .first;
        expect(
          find.descendant(of: profileButton, matching: avatar),
          findsOneWidget,
        );
        expect(
          tester.widget<AccountNavBarAvatar>(avatar).selected,
          selected == HomeTab.me,
        );
        final tokens = tester.element(bar).tt;
        final theme = Theme.of(tester.element(bar));
        final graph = inBar(find.byIcon(TenturaIcons.graph));
        final disk = circularGlyphDecoration(graph);
        expect(disk, findsOneWidget);
        final fieldSelected = selected == HomeTab.constellation;
        final requestGlyph = inBar(
          find.byIcon(
            selected == HomeTab.work ? Icons.work : Icons.work_outline,
          ),
        );
        final inactive =
            NavigationBarTheme.of(
              tester.element(bar),
            ).iconTheme?.resolve(const {})?.color ??
            theme.colorScheme.onSurfaceVariant;
        final decoration =
            tester.widget<DecoratedBox>(disk).decoration as BoxDecoration;
        expect(
          decoration.border,
          Border.all(
            width: fieldSelected ? 2 : 1,
            color: fieldSelected ? tokens.skyBorder : inactive,
          ),
        );
        expect(
          tester.widget<Icon>(graph).color ??
              IconTheme.of(tester.element(graph)).color,
          fieldSelected ? tokens.info : inactive,
        );
        for (final glyph in [
          requestGlyph,
          inBar(find.byIcon(Icons.forum_outlined)),
          inBar(find.byIcon(Icons.notifications_outlined)),
        ]) {
          expect(glyph, findsOneWidget);
          expect(circularGlyphDecoration(glyph), findsNothing);
        }
        final field = inBar(find.text('Поле'));
        expect(field, findsOneWidget);
        expect(
          tester.getRect(field).top,
          greaterThanOrEqualTo(tester.getRect(disk).bottom - 0.5),
        );
        double baseline(Finder label) {
          final paragraph = tester.renderObject<RenderParagraph>(label);
          return tester.getTopLeft(label).dy +
              paragraph.getDryBaseline(
                paragraph.constraints,
                TextBaseline.alphabetic,
              )!;
        }

        var right = 0.0;
        for (final label in [
          'Посты',
          'Запросы',
          'Поле',
          'Активность',
          'Профиль',
        ]) {
          final text = inBar(find.text(label));
          expectLabelInWindow(tester, text, const Size(375, 667));
          final item = find
              .ancestor(of: text, matching: find.bySubtype<InkResponse>())
              .first;
          final rect = tester.getRect(item);
          expect(rect.left, greaterThanOrEqualTo(right - .01));
          right = rect.right;
          expect(rect.right, lessThanOrEqualTo(375));
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(rect.bottom, lessThanOrEqualTo(667));
          if (label == 'Профиль') {
            expect(
              tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
              isFalse,
            );
            expect(rect.contains(tester.getCenter(avatar)), isTrue);
          }
          expect(baseline(text), closeTo(baseline(field), 1), reason: label);
        }
      },
    );
  }

  for (final (mode, theme) in [
    ('light', TenturaTheme.light()),
    ('dark', TenturaTheme.dark()),
  ]) {
    testWidgets(
      'Profile navigation: $mode bottom navigation paints a flat divided surface and legible destinations',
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
          l10n.profile,
        ]) {
          expect(inside(find.text(label)), findsOneWidget);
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
