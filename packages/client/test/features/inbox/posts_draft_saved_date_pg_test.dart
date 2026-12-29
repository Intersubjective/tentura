@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/phone_surface.dart';
import '../../support/production_receipt_transport.dart';
import 'post_feed_card_test_support.dart';
import 'posts_tab_wire_test_support.dart';

// The seeded owner in the disposable Postgres/GraphQL transport.
const _viewer = 'Ua00000000001';

void main() {
  testWidgets('Drafts displays the age and calendar date of the last save', (
    tester,
  ) async {
    const excerpt = 'Notes for the next walk';
    final transport = (await tester.runAsync(
      ProductionReceiptTransport.start,
    ))!;
    try {
      Future<Map<String, dynamic>> mutate(String query) async {
        final response = (await tester.runAsync(
          () => transport.graphql(_viewer, {'query': query}),
        ))!;
        final envelope = jsonDecode(response.body) as Map<String, dynamic>;
        expect(envelope['errors'], isNull, reason: response.body);
        return envelope['data'] as Map<String, dynamic>;
      }

      final created = await mutate('''
mutation { beaconCreate(kind: 1, draft: true) { id } }
''');
      final id = (created['beaconCreate'] as Map)['id'] as String;
      final before = DateTime.now();
      final saved = await mutate('''
mutation {
  postUpdateDraft(id: "$id", body: "$excerpt", forwardPolicy: 1,
    lifetimeHours: 72) { id }
}
''');
      final after = DateTime.now();
      expect(saved['postUpdateDraft'], {'id': id});

      const locale = Locale('en');
      addTearDown(() => RelativeTimestampTicker.debugClock = null);
      Future<String> draftCopyAt(DateTime now) async {
        RelativeTimestampTicker.debugClock = () => now;
        late String copy;
        await withPostsTab(
          tester,
          size: kPhoneSurface,
          locale: locale,
          clock: () => now,
          wire: PostsTabWire(
            [],
            myPostsResponse: (request) => transport.graphql(
              _viewer,
              jsonDecode(request.body) as Map<String, dynamic>,
            ),
          ),
          body: (_) async {
            await pickPostsFilter(tester, current: 'Active', next: 'Drafts');
            final card = postRowWith(excerpt);
            expectVisibleOnSurface(tester, card);
            copy = cardCopy(card);
          },
        );
        return copy;
      }

      final recent = await draftCopyAt(after);
      // Draft metadata uses a relative age for the first week, then the
      // saved calendar date (including the year only across a year boundary).
      final later = after.add(const Duration(days: 8));
      final older = await draftCopyAt(later);
      final l10n = lookupL10n(locale);
      String dateLabel(DateTime day) =>
          (day.year == later.year
                  ? DateFormat.MMMEd('en')
                  : DateFormat.yMMMEd('en'))
              .format(day);
      // Allow either calendar date if saving spans local midnight.
      final saveDates = {dateLabel(before), dateLabel(after)};
      final epoch = DateFormat.yMMMEd('en').format(
        DateTime.fromMillisecondsSinceEpoch(0),
      );
      expect(
        {'just saved': recent, 'more than a week old': older},
        {
          'just saved': allOf(
            contains(l10n.postDraftEdited(l10n.relativeTimeJustNow)),
            isNot(contains(epoch)),
          ),
          'more than a week old': allOf(
            anyOf(saveDates.map(contains).toList()),
            isNot(contains(epoch)),
          ),
        },
        reason:
            'Drafts shows an editing age or the real saved date, not the epoch',
      );
    } finally {
      await tester.runAsync(transport.close);
    }
  });
}
