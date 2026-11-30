import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/updates/updates_receipt_display_copy.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

void main() {
  test(
    'UTC notification history distinguishes a calendar deadline from midnight',
    () {
      final now = DateTime.now();
      final yearSuffix = now.year == 2026 ? '' : ' 2026';
      String copy(L10n l10n, String key, String deadline) =>
          resolveUpdatesFeedRowCopy(
            title: 'Deadline changed',
            body: '',
            presentationKey: key,
            presentationPayloadJson: jsonEncode({
              'newEndAt': deadline,
              'actorName': 'Anna',
            }),
            l10n: l10n,
          ).headline;

      expect(
        {
          for (final l10n in [L10nEn(), L10nRu()])
            l10n.localeName: [
              for (final key in ['deadline_changed', 'deadline_reminder']) ...[
                copy(l10n, key, '2026-11-28'),
                copy(l10n, key, '2026-11-28T00:00:00Z'),
              ],
            ],
        },
        {
          'en': [
            'Anna moved the deadline to 28 Nov$yearSuffix',
            'Anna moved the deadline to 28 Nov$yearSuffix, 00:00',
            'Deadline: 28 Nov$yearSuffix',
            'Deadline: 28 Nov$yearSuffix, 00:00',
          ],
          'ru': [
            'Anna: новый срок — 28 ноября$yearSuffix',
            'Anna: новый срок — 28 ноября$yearSuffix, 00:00',
            'Срок: 28 ноября$yearSuffix',
            'Срок: 28 ноября$yearSuffix, 00:00',
          ],
        },
      );
    },
    skip: DateTime.utc(2026, 11, 28).toLocal().timeZoneOffset == Duration.zero
        ? false
        : 'Run under TZ=UTC to exercise UTC recipient copy.',
  );

  final year = DateTime.now().year;
  final calendarDay = '$year-11-29';
  final evening = DateTime(year, 11, 21, 18).toUtc().toIso8601String();

  for (final (l10n, named, generic, timed, reminder, timedReminder) in [
    (
      L10nEn(),
      'Anna moved the deadline to 29 Nov',
      'Deadline moved to 29 Nov',
      'Anna moved the deadline to 21 Nov, 18:00',
      'Deadline: 29 Nov',
      'Deadline: 21 Nov, 18:00',
    ),
    (
      L10nRu(),
      'Anna: новый срок — 29 ноября',
      'Новый срок — 29 ноября',
      'Anna: новый срок — 21 ноября, 18:00',
      'Срок: 29 ноября',
      'Срок: 21 ноября, 18:00',
    ),
  ]) {
    String headline(String key, String deadline, {String? actorName}) =>
        resolveUpdatesFeedRowCopy(
          title: 'Deadline changed',
          body: '',
          presentationKey: key,
          presentationPayloadJson: jsonEncode({
            'newEndAt': deadline,
            'actorName': ?actorName,
          }),
          l10n: l10n,
        ).headline;

    group(
      'Deadline headlines in Notification history (${l10n.localeName})',
      () {
        test(
          'a named change omits time for a calendar day and keeps an evening time',
          () {
            expect(
              headline('deadline_changed', evening, actorName: 'Anna'),
              timed,
            );
            expect(
              headline('deadline_changed', calendarDay, actorName: 'Anna'),
              named,
            );
          },
        );

        test('a change without an actor still shows the date', () {
          expect(headline('deadline_changed', calendarDay), generic);
        });

        test(
          'a reminder omits time for a calendar day and keeps an evening time',
          () {
            expect(headline('deadline_reminder', evening), timedReminder);
            expect(headline('deadline_reminder', calendarDay), reminder);
          },
        );
      },
    );
  }
}
