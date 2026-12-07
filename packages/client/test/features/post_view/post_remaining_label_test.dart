import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/data/gql/_g/constellation_field_fetch.data.gql.dart';
import 'package:tentura/features/constellation/data/model/constellation_field_mapper.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/widget/post_conversation_row.dart';
import 'package:tentura/features/post_view/ui/post_remaining_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/phone_surface.dart';

void main() {
  group('ceil days (boundary)', () {
    test('2 d 1 h counts as 3 d', () {
      expect(postRemainingCeilDaysForTests(const Duration(hours: 49)), 3);
    });
  });

  group('display hours (ceiling below day bucket)', () {
    test('5 h 59 min rounds up to 6 h', () {
      expect(
        postRemainingDisplayHoursForTests(
          const Duration(hours: 5, minutes: 59),
        ),
        6,
      );
    });

    test('23 h 59 min stays 23 h before the day bucket', () {
      expect(
        postRemainingDisplayHoursForTests(
          const Duration(hours: 23, minutes: 59),
        ),
        23,
      );
    });
  });

  group('fresh lifetime buckets (EN)', () {
    final l10n = L10nEn();

    test('6 h reads 6 h', () {
      expect(postRemainingLabel(l10n, const Duration(hours: 6)), '6 h left');
    });

    test('5 h 59 min reads 6 h', () {
      expect(
        postRemainingLabel(l10n, const Duration(hours: 5, minutes: 59)),
        '6 h left',
      );
    });

    test('24 h reads 1 d', () {
      expect(postRemainingLabel(l10n, const Duration(hours: 24)), '1 d left');
    });

    test('72 h reads 3 d', () {
      expect(postRemainingLabel(l10n, const Duration(hours: 72)), '3 d left');
    });
  });

  group('warn threshold (D5, 3 h)', () {
    test('exactly 3 h is neutral', () {
      expect(postLifetimeShowsWarn(const Duration(hours: 3)), isFalse);
    });

    test('just below 3 h warns', () {
      expect(
        postLifetimeShowsWarn(const Duration(hours: 2, minutes: 59)),
        isTrue,
      );
    });

    test('archived marker is never warn', () {
      final l10n = L10nEn();
      final metadata = postLifetimePlateMetadataForDeadline(
        l10n,
        now: DateTime.utc(2026, 1, 1),
        expiresAt: DateTime.utc(2026, 1, 1).subtract(const Duration(hours: 1)),
        archived: true,
        visible: true,
      );
      expect(metadata.warn, isFalse);
      expect(metadata.label, l10n.postArchivedMarker);
    });
  });

  group('Post remaining lifetime label in Russian', () {
    final l10n = L10nRu();
    for (final entry in <Duration, String>{
      const Duration(hours: 72): 'осталось 3 д',
      const Duration(hours: 47, minutes: 59): 'осталось 2 д',
      const Duration(hours: 24): 'осталось 1 д',
      const Duration(hours: 23, minutes: 59): 'осталось 23 ч',
      const Duration(hours: 6): 'осталось 6 ч',
      const Duration(hours: 5, minutes: 59): 'осталось 6 ч',
      const Duration(hours: 1): 'осталось 1 ч',
      const Duration(minutes: 59): 'осталось 59 мин',
      const Duration(minutes: 1): 'осталось 1 мин',
      const Duration(seconds: 10): 'осталось 1 мин',
      Duration.zero: 'осталось 1 мин',
    }.entries) {
      test('${entry.key} is formatted as ${entry.value}', () {
        expect(postRemainingLabel(l10n, entry.key), entry.value);
      });
    }
  });

  group('Field wire → lifetime metadata', () {
    test('mapped Post expiry drives warn under 3 h', () {
      final now = DateTime.utc(2026, 10, 26, 12);
      final payload = GConstellationFieldFetchData.fromJson({
        '__typename': 'query_root',
        'constellationField': {
          '__typename': 'v2_ConstellationField',
          'loadedAt': now.toIso8601String(),
          'context': '',
          'peersCapped': false,
          'requestsCapped': false,
          'directContactIds': <String>[],
          'peers': <dynamic>[],
          'edges': <dynamic>[],
          'requests': <dynamic>[],
          'posts': [
            {
              '__typename': 'v2_ConstellationPost',
              'id': 'Bpost00000001',
              'authorId': 'Uauthor000001',
              'lastActivityAt': '2026-10-25T12:00:00.000Z',
              'rootExcerpt': 'Who has a ladder?',
              'isPinned': true,
              'has_unread': false,
              'hiddenReachCount': 0,
              'expiresAt': now.add(const Duration(hours: 2)).toIso8601String(),
              'status': 0,
            },
          ],
          'memberWebs': <dynamic>[],
          'anchorProjection': {
            '__typename': 'v2_ConstellationAnchorProjection',
            'revision': '0',
            'anchors': <dynamic>[],
            'pinnedPeers': <dynamic>[],
            'pinnedRequests': <dynamic>[],
            'supportPeers': <dynamic>[],
            'supportEdges': <dynamic>[],
            'serverFilteredBeaconIds': <String>[],
            'serverFilteredBeaconCount': 0,
          },
        },
      })!;
      final post = mapConstellationFieldFromFieldFetch(
        payload.constellationField,
      ).posts.single;
      final l10n = L10nEn();
      final metadata = postLifetimePlateMetadataForDeadline(
        l10n,
        now: now,
        expiresAt: post.expiresAt,
        archived: false,
        visible: true,
      );
      expect(metadata.warn, isTrue);
      expect(metadata.label, '⏳ 2 h left');
    });
  });

  group('375×667 RU Posts row lifetime warn tone', () {
    final now = DateTime.utc(2026, 10, 2, 12);
    final expiresAt = now.add(const Duration(hours: 2));

    setUp(() => RelativeTimestampTicker.debugClock = () => now);
    tearDown(() => RelativeTimestampTicker.debugClock = null);

    testWidgets('under 3 h uses warn on the lifetime chip', (tester) async {
      await usePhoneSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('ru'),
          home: Scaffold(
            body: TenturaResponsiveScope(
              child: PostConversationRow(
                post: PostSummary(
                  id: 'P-warn',
                  authorId: 'U1',
                  authorName: 'Олег',
                  rootExcerpt: 'Скоро закроется',
                  lastMessageExcerpt: 'Ответ',
                  lastActivityAt: now,
                  expiresAt: expiresAt,
                ),
                now: now,
                onOpen: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('⏳', findRichText: true), findsOneWidget);
      expect(
        find.textContaining('осталось 2 ч', findRichText: true),
        findsOneWidget,
      );

      final lifetime = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('PostConversation.Lifetime')),
          matching: find.byType(Text),
        ),
      );
      final tt = tester.element(find.byType(TenturaResponsiveScope)).tt;
      expect(lifetime.style?.color, tt.warn);
    });
  });
}
