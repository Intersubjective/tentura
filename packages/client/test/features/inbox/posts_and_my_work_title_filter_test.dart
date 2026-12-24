import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/ui/widget/posts_tab_view.dart';

import 'posts_tab_wire_test_support.dart';

void main() {
  for (final (locale, title, oldPrefix, active, drafts) in [
    (const Locale('en'), 'Posts', 'Drafts:', 'Active', 'Drafts'),
    (const Locale('ru'), 'Посты', 'Черновики:', 'Активные', 'Черновики'),
  ]) {
    for (final viewport in postsTabViewports) {
      testWidgets(
        'the Posts feed uses the Drafts chip without a toolbar filter or shortcut tile (${locale.languageCode}, ${viewport.name})',
        (tester) async {
          final now = DateTime.now().toUtc();
          await withPostsTab(
            tester,
            size: viewport.size,
            locale: locale,
            wire: PostsTabWire([
              myPostsWireRow(
                id: 'Blive0000001',
                excerpt: 'An active post',
                lastActivityAt: now,
                expiresAt: now.add(const Duration(days: 1)),
              ),
              myPostsWireRow(
                id: 'Bdraft000001',
                excerpt: 'An unpublished draft',
                isAuthor: true,
                status: 3,
                lastActivityAt: now,
              ),
            ]),
            body: (h) async {
              expect(find.text(title).hitTestable(), findsOneWidget);
              expect(find.text('An active post'), findsOneWidget);
              expect(h.cubit.state.drafts, hasLength(1));
              final feed = find.byType(PostsTabView);
              expect(
                (
                  titleControls: find
                      .byType(TenturaTitleFilterControls)
                      .evaluate()
                      .length,
                  tiles: find
                      .descendant(of: feed, matching: find.byType(ListTile))
                      .evaluate()
                      .length,
                  oldCountText: find
                      .textContaining(oldPrefix, findRichText: true)
                      .evaluate()
                      .length,
                ),
                (titleControls: 0, tiles: 0, oldCountText: 0),
              );
              expect(postsDraftBadge(drafts, count: 1), findsOneWidget);
              await pickPostsFilter(tester, current: active, next: drafts);
              expect(find.text('An unpublished draft'), findsOneWidget);
              expect(find.text('An active post'), findsNothing);
            },
          );
        },
      );
    }
  }
}
