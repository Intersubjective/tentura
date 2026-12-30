import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_nav_destinations.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/home/ui/widget/my_work_navbar_item.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

Future<void> pumpHomeNavigation(
  WidgetTester tester,
  HomeAttentionCubit home, {
  HomeTab active = HomeTab.work,
  bool rail = false,
  Locale locale = const Locale('en'),
  double textScale = 1,
  Widget Function(Widget)? wrap,
}) async {
  home.setActiveHomeTab(active);
  final index = HomeTabSpec.forTab(active).index;
  final app = BlocProvider.value(
    value: home,
    child: MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: Builder(
        builder: (context) => rail
            ? Material(
                child: HomeRailLayout(
                  selectedTabIndex: index,
                  onTabSelected: (_) {},
                  child: const SizedBox.expand(),
                ),
              )
            : HomeRailLayout.compact(
                bottomBar: HomeBottomNavigationBar(
                  selectedIndex: HomeTabSpec.destinationIndexFor(index),
                  onDestinationSelected: (_) {},
                  destinations: [
                    for (final d in homeNavDestinations(L10n.of(context)!))
                      HomeNavDestination(
                        icon: d.icon,
                        selectedIcon: d.selectedIcon,
                        label: d.label,
                      ),
                  ],
                ),
                child: const SizedBox.expand(),
              ),
      ),
    ),
  );
  await tester.pumpWidget(wrap?.call(app) ?? app);
  await tester.pumpAndSettle();
}

/// The tappable destination, not the smaller icon or selection highlight.
Finder homeNavDestinationContaining(Finder icon) => find
    .ancestor(
      of: icon,
      matching: find.byWidgetPredicate(
        (widget) => widget is InkResponse && widget.onTap != null,
      ),
    )
    .first;

Finder get requestsCount => find.byKey(MyWorkNavbarItem.countKey);
Finder get requestsDot => find.byKey(MyWorkNavbarItem.dotKey);

typedef RequestsMarkers = ({int pills, List<String?> numbers, int dots});

/// Captures what the mounted navigation renders without changing its state.
RequestsMarkers requestsMarkers(WidgetTester tester) => (
  pills: requestsCount.evaluate().length,
  numbers: tester
      .widgetList<Text>(
        find.descendant(of: requestsCount, matching: find.byType(Text)),
      )
      .map((text) => text.data ?? text.textSpan?.toPlainText())
      .toList(),
  dots: requestsDot.evaluate().length,
);

Matcher showsRequestsMarkers({int count = 0, bool unread = false}) =>
    isA<RequestsMarkers>()
        .having((value) => value.pills, 'count pills', count > 0 ? 1 : 0)
        .having((value) => value.numbers, 'visible numbers', [
          if (count > 0) '$count',
        ])
        .having((value) => value.dots, 'unread dots', unread ? 1 : 0);

final class NavTestPosts implements PostsRepositoryPort {
  int unreadCount = 0;

  @override
  Future<List<PostSummary>> myPosts() async => [
    PostSummary(
      id: 'post-1',
      authorId: 'Uauthor',
      authorName: 'Author',
      lastActivityAt: DateTime.utc(2026, 10, 2),
      unreadCount: unreadCount,
    ),
  ];

  @override
  Future<PostSummary?> postSummary(String id) async => null;
}
