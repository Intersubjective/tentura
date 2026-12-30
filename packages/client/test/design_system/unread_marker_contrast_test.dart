import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/beacon_view/beacon_surface_tabs_test.dart'
    show registerDiscussionAndPeopleBadgeContrast;
import '../features/beacon_view/beacon_view_tabs_badge_wire_test.dart'
    show registerWireDiscussionBadgeContrast;
import '../features/constellation/constellation_app_bar_test.dart'
    show registerFieldControlContrast;
import '../features/constellation/constellation_field_unread_glow_highlight_test.dart'
    show registerFieldMapDotContrast;
import '../features/constellation/dashboard/calendar/dashboard_calendar_test.dart'
    show registerFieldCalendarContrast;
import '../features/constellation/dashboard/news/dashboard_news_test.dart'
    show registerFieldNewsContrast;
import '../features/home/nav_unread_dot_position_test.dart'
    show registerHomeNavigationDotContrast;
import '../features/inbox/activity_stream_view_test.dart'
    show registerForYouRequestContrast;
import '../features/inbox/post_feed_card_footer_test.dart'
    show registerPostFooterContrast;
import '../features/inbox/posts_tab_test.dart' show registerPostsFeedContrast;
import '../features/my_work/my_work_closed_request_card_test.dart'
    show registerRequestsCardContrast;
import '../support/phone_surface.dart';
import '../support/unread_marker_expectations.dart';
import '../ui/widget/basic_chat_body_test.dart' show registerChatJumpContrast;
import 'tentura_underline_tabs_test.dart' show registerPlanDotContrast;

void main() {
  // Keep the audit in one entry point. Register the actual screen and widget
  // fixtures here rather than rebuilding their badges on stand-in surfaces.
  group('Plan tab', registerPlanDotContrast);
  group('Field controls', registerFieldControlContrast);
  group('Field Overview and news', registerFieldNewsContrast);
  group('Field calendar', registerFieldCalendarContrast);
  group('Request surface tabs', registerDiscussionAndPeopleBadgeContrast);
  group('Post card footer', registerPostFooterContrast);
  group('For You Request card', registerForYouRequestContrast);
  group('Chat jump control', registerChatJumpContrast);
  group('Requests card', registerRequestsCardContrast);
  group('Discussion wire response', registerWireDiscussionBadgeContrast);
  group('Field map', registerFieldMapDotContrast);
  group('Home navigation bar and rail', registerHomeNavigationDotContrast);
  group('Posts feed', registerPostsFeedContrast);

  for (final theme in unreadMarkerThemes) {
    for (final count in [false, true]) {
      testWidgets(
        'Unread marker: plain ${count ? 'count' : 'dot'} contrasts with the page in ${theme.brightness.name}',
        (tester) async {
          await usePhoneSurface(tester);
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Center(
                  child: count ? const Badge(label: Text('3')) : const Badge(),
                ),
              ),
            ),
          );
          final marker = find.byType(Badge);
          expectMarkerContrast(
            paintedMarkerFill(tester, marker),
            theme.scaffoldBackgroundColor,
            reason: 'Unread markers need at least 3:1 against the page',
          );
        },
      );
    }
  }
}
