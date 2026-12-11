import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/credentials/ui/screen/credentials_screen.dart';
import 'package:tentura/features/friends/ui/invite_accepted_subtitle.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/profile_presence_line.dart';
import 'package:tentura/ui/util/relative_time.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
  });

  final now = DateTime(2026, 6, 12, 0, 30);
  // Card visual | card spoken | unbounded age | invite | presence.
  // When the offer and credential differ from the unbounded age, append
  // their weekday date and date-with-year, respectively.
  for (final (label, age, en, ru) in [
    (
      '59 seconds',
      const Duration(seconds: 59),
      'now|just now|Just now|Joined Just now|Last seen just now',
      'сейчас|только что|Только что|Присоединился(-ась) Только что|Был(а) только что',
    ),
    (
      '59 minutes across midnight',
      const Duration(minutes: 59),
      '59m|59 minutes ago|59m ago|Joined 59m ago|Last seen 59m ago',
      '59 мин|59 минут назад|59 мин. назад|Присоединился(-ась) 59 мин. назад|Был(а) 59 мин. назад',
    ),
    (
      '23 hours',
      const Duration(hours: 23),
      '23h|23 hours ago|23h ago|Joined 23h ago|Last seen 23h ago',
      '23 ч|23 часа назад|23 ч назад|Присоединился(-ась) 23 ч назад|Был(а) 23 ч назад',
    ),
    (
      '6 days 23 hours spans 7 calendar days',
      const Duration(days: 6, hours: 23),
      '6d|6 days ago|7d ago|Joined 7d ago|Last seen Jun 5, 2026',
      '6 дн.|6 дней назад|7 дн. назад|Присоединился(-ась) 7 дн. назад|Был(а) 5 июн. 2026\u202Fг.',
    ),
    (
      '7 days',
      const Duration(days: 7),
      'Fri, Jun 5|Fri, Jun 5|7d ago|Joined on Jun 5|Last seen Jun 5, 2026|Fri, Jun 5|Jun 5, 2026',
      'пт, 5 июн.|пт, 5 июн.|7 дн. назад|Присоединился(-ась) 5 июн.|Был(а) 5 июн. 2026\u202Fг.|пт, 5 июн.|5 июн. 2026\u202Fг.',
    ),
    (
      '8 days',
      const Duration(days: 8),
      'Thu, Jun 4|Thu, Jun 4|8d ago|Joined on Jun 4|Last seen Jun 4, 2026|Thu, Jun 4|Jun 4, 2026',
      'чт, 4 июн.|чт, 4 июн.|8 дн. назад|Присоединился(-ась) 4 июн.|Был(а) 4 июн. 2026\u202Fг.|чт, 4 июн.|4 июн. 2026\u202Fг.',
    ),
    (
      'future',
      const Duration(days: -8),
      'now|just now|Just now|Joined Just now|Last seen just now',
      'сейчас|только что|Только что|Присоединился(-ась) Только что|Был(а) только что',
    ),
  ]) {
    for (final (language, copy) in [('en', en), ('ru', ru)]) {
      test('$language: $label', () {
        final expected = copy.split('|');
        final locale = Locale(language);
        final l10n = lookupL10n(locale);
        final when = now.subtract(age).toUtc();
        expect([
          relativeOrDate(when: when, now: now, l10n: l10n),
          cardRelativeAgeSpoken(when: when, now: now, l10n: l10n),
          compactRelativeTimeAgo(when: when, now: now, l10n: l10n),
          inviteAcceptedSubtitle(l10n: l10n, acceptedAt: when, now: now),
          profilePresenceDisplayLine(
            l10n: l10n,
            locale: locale,
            lastSeenAt: when,
            now: now,
          ),
        ], expected.take(5));

        final (offer, credential) = expected.length == 5
            ? (expected[2], expected[2])
            : (expected[5], expected[6]);
        expect(
          HelpOfferTile.formatTimestamp(when, now: now, l10n: l10n),
          offer,
          reason: 'Help offer age',
        );
        expect(
          CredentialsScreen.formatTimestamp(when, now: now, l10n: l10n),
          credential,
          reason: 'Credential age',
        );
      });
    }
  }
}
