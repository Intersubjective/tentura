import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/friends/domain/entity/person_list_meta.dart';
import 'package:tentura/features/friends/ui/people_new_subtitle.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

void main() {
  group('New reasons use idiomatic relative time', () {
    final now = DateTime.utc(2026, 11, 5, 15);
    final oneMinuteAgo = now.subtract(const Duration(minutes: 1));
    for (final (l10n, expected) in [
      (
        L10nEn(),
        [
          'Joined via your invite · Just now',
          'You trusted them · 1m ago',
          'Trust is mutual · Just now',
          'Trust is mutual · 1m ago',
        ],
      ),
      (
        L10nRu(),
        [
          'Принял ваше приглашение · Только что',
          'Вы доверяете · 1 мин. назад',
          'Взаимное доверие · Только что',
          'Взаимное доверие · 1 мин. назад',
        ],
      ),
    ]) {
      test('New reasons read naturally in ${l10n.localeName}', () {
        expect([
          for (final (reason, since) in [
            (PersonNewReason.invite, now),
            (PersonNewReason.trusted, oneMinuteAgo),
            (PersonNewReason.mutual, now),
            (PersonNewReason.mutual, oneMinuteAgo),
          ])
            peopleNewSectionSubtitle(
              l10n: l10n,
              reason: reason,
              newSince: since,
              now: now,
            ),
        ], expected);
      });
    }
  });
}
