@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/production_receipt_transport.dart';
import '../../support/typography_expectations.dart';
import 'post_feed_card_test_support.dart';
import 'posts_tab_wire_test_support.dart';

void main() {
  for (final (size, locale) in [
    (kPhoneSurface, const Locale('ru')),
    (kNarrowPhoneSurface, const Locale('en')),
  ]) {
    testWidgets(
      'Posts show participant faces alongside counts at '
      '${size.width.toInt()}×${size.height.toInt()} (${locale.languageCode})',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        const excerpt = 'Weekend walk';
        const owner = 'Ua00000000001';
        const peers = {'Ua00000000002', 'Ua00000000003', 'Ua00000000004'};
        final transport = (await tester.runAsync(
          () => ProductionReceiptTransport.start(postParticipantsFixture: true),
        ))!;
        try {
          await withPostsTab(
            tester,
            size: size,
            locale: locale,
            wire: PostsTabWire(
              [],
              myPostsResponse: (request) => transport.graphql(
                owner,
                jsonDecode(request.body) as Map<String, dynamic>,
              ),
            ),
            body: (_) async {
              expect(tester.takeException(), isNull);
              final card = postRowWith(excerpt);
              expectVisibleOnSurface(tester, card);
              Finder onCard(Finder finder) =>
                  find.descendant(of: card, matching: finder);
              final l10n = lookupL10n(locale);
              for (final segment in [
                l10n.postConversationPeople(peers.length + 1),
                l10n.postCardReplies(3),
                l10n.postConversationNotOpened(2),
                l10n.postConversationDeclined(1),
              ]) {
                final count = onCard(
                  find.textContaining(segment, findRichText: true),
                );
                expectVisibleOnSurface(tester, count);
                expect(
                  tester.renderObject<RenderParagraph>(count).didExceedMaxLines,
                  isFalse,
                  reason: 'show the complete count: $segment',
                );
              }
              // Count participant avatars, not the author's avatar or an empty
              // stack. A compact card may show fewer than all three.
              final faces = onCard(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is TenturaAvatar &&
                      peers.contains(widget.profile.id),
                  description: 'an avatar of a participant from MyPosts',
                ),
              );
              int visibleFaces() {
                final cardBounds = tester.getRect(card);
                return faces.evaluate().where((element) {
                  final bounds = tester.getRect(
                    find.byElementPredicate(
                      (candidate) => identical(candidate, element),
                    ),
                  );
                  return !bounds.isEmpty &&
                      cardBounds.intersect(bounds) == bounds;
                }).length;
              }

              final visibleOnPhone = visibleFaces();

              // The very same response shows faces on desktop. Check this
              // before asserting the phone result to rule out a bad fixture.
              tester.view.physicalSize = const Size(1280, 800);
              await settlePostsTab(tester);
              expect(visibleFaces(), greaterThan(0), reason: 'desktop control');
              expect(
                visibleOnPhone,
                greaterThan(0),
                reason: 'show at least one participant face on the phone',
              );
            },
          );
        } finally {
          await tester.runAsync(transport.close);
        }
      },
    );
  }
}
