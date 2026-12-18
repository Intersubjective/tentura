import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import '../test/features/inbox/posts_tab_wire_test_support.dart';
import '../test/support/alignment_expectations.dart';
import '../test/support/phone_surface.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final isAuthor in [false, true]) {
    final attribution = isAuthor ? 'Your post' : 'via Joris';
    testWidgets(
      'Chrome announces $attribution in one summary and opens from the header or button',
      (tester) async {
        final now = DateTime.now().toUtc();
        const author = 'Sasha Moreno';
        const excerpt = 'Meet at the trailhead, bring water';
        const id = 'Bpostwire0001';
        await withPostsTab(
          tester,
          size: kPhoneSurface,
          locale: const Locale('en'),
          wire: PostsTabWire([
            myPostsWireRow(
                id: id,
                excerpt: excerpt,
                lastActivityAt: now,
                isAuthor: isAuthor,
                expiresAt: now.add(const Duration(hours: 18)),
              )
              ..['authorName'] = author
              ..['forwardedByName'] = isAuthor ? null : 'Joris'
              ..['participantCount'] = 1
              ..['replyCount'] = 3,
          ]),
          body: (h) async {
            final body = find.text(excerpt);
            expect(body, findsOneWidget);
            // Read labels from Chrome's accessibility DOM, not just the widgets.
            final elements = web.document.querySelectorAll('flt-semantics');
            final labels = <web.Element, String>{};
            for (var i = 0; i < elements.length; i++) {
              final element = elements.item(i)! as web.Element;
              labels[element] =
                  element.getAttribute('aria-label') ??
                  (element.querySelector('flt-semantics') == null
                      ? element.textContent
                      : null) ??
                  '';
            }
            final summaries = labels.values.where(
              (label) => label.contains(excerpt),
            );
            expect(summaries, hasLength(1));
            expect(
              summaries.single,
              allOf(
                contains(author),
                contains(attribution),
                contains('18 hours left'),
                contains('2 people · 3 replies'),
                isNot(contains('Open')),
              ),
            );
            if (isAuthor) {
              expect(
                labels.values.where(RegExp(r'\bvia\b|\bto you\b').hasMatch),
                isEmpty,
              );
              expect(
                labels.values.where((label) => label.contains(attribution)),
                hasLength(1),
              );
            }
            final actions = labels.entries.where(
              (entry) => entry.value == 'Open',
            );
            expect(actions, hasLength(1));
            expect(actions.single.key.getAttribute('role'), 'button');

            final header = find.text(author).hitTestable();
            expect(header, findsOneWidget);
            await tester.tap(header);
            await settlePostsTab(tester);
            expect(h.openedChats, [id]);

            final open = find.widgetWithText(TextButton, 'Open').hitTestable();
            expect(open, findsOneWidget);
            await tester.tap(open);
            await settlePostsTab(tester);
            expect(h.openedChats, [id, id]);
          },
        );
      },
    );
  }
}

Future<void> checkPostActionEdges(WidgetTester tester) async {
  const post = 'Bpostwire0001';
  const draft = 'Bdraft000001';
  final now = DateTime.now().toUtc();
  await withPostsTab(
    tester,
    size: kPhoneSurface,
    locale: const Locale('en'),
    wire: PostsTabWire([
      myPostsWireRow(id: post, excerpt: 'Bring water', lastActivityAt: now),
      myPostsWireRow(
        id: draft,
        excerpt: 'Garden tools',
        lastActivityAt: now,
        isAuthor: true,
        status: 3,
      ),
    ]),
    body: (h) async {
      final l10n = L10n.of(tester.element(find.text('Bring water')))!;
      Future<void> edge(Finder action) async {
        // Open and Continue share their destination with the body. A tap
        // falling through to that body must not satisfy the route assertion.
        expect(missedTargetEdges(tester, action), isEmpty, reason: '$action');
        await tester.tapAt(
          tester.getCenter(action) - const Offset(0, 23),
        );
        await settlePostsTab(tester);
      }

      Future<void> bodyEdge(String id) async {
        final rect = tester.getRect(find.byKey(ValueKey(id)));
        await tester.tapAt(
          rect.centerLeft + const Offset(1, 0),
        );
        await settlePostsTab(tester);
      }

      await bodyEdge(post);
      expect(h.openedChats, [post]);
      expect(h.composerDraftIds, isEmpty);
      await edge(find.widgetWithText(TextButton, l10n.postCardOpen));
      expect(h.openedChats, [post, post]);
      expect(h.composerDraftIds, isEmpty);
      await pickPostsFilter(
        tester,
        current: l10n.postsFilterActive,
        next: l10n.postsFilterDrafts,
      );
      await bodyEdge(draft);
      Navigator.of(tester.element(find.byType(PostCreateScreen))).pop();
      await settlePostsTab(tester);
      expect(h.composerDraftIds, [draft]);
      final card = find.byKey(const ValueKey(draft));
      await edge(
        find.descendant(of: card, matching: find.byIcon(Icons.more_vert)),
      );
      final entry = find.text(l10n.buttonDelete);
      expect(entry, findsOneWidget);
      expect(h.composerDraftIds, [draft]);
      Navigator.of(tester.element(entry)).pop();
      await settlePostsTab(tester);
      await edge(
        find.descendant(of: card, matching: find.bySubtype<FilledButton>()),
      );
      expect(h.composerDraftIds, [draft, draft]);
      expect(h.openedChats, [post, post]);
    },
  );
}
