@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_cooperation_fixture.dart';

Future<void> main() => controlTests('personal_alerts', (fixture) {
  test(
    'each preference patch changes only its field in both app and assistant',
    () async {
      final c = fixture();
      const until = '2031-02-03T04:05:06.000Z';
      final votes = await c.viewer.rows('vote_user');
      var expected = await c.preferences();
      for (final (input, field, value) in <(String, String, Object)>[
        ('push_categories', 'pushCategories', ['ambient']),
        ('email_categories', 'emailCategories', ['connections']),
        (
          'muted_in_app_event_classes',
          'mutedInAppEventClasses',
          ['coordination_churn'],
        ),
        ('quiet_hours_start', 'quietHoursStart', 1439),
        ('quiet_hours_end', 'quietHoursEnd', 0),
        ('tz_offset_minutes', 'tzOffsetMinutes', -240),
        ('email_digest', 'emailDigest', 'weekly'),
        ('snooze_until', 'snoozeUntil', until),
        ('lock_screen_safe', 'lockScreenSafe', true),
        ('locale', 'locale', 'ru'),
        ('push_categories', 'pushCategories', <String>[]),
        ('email_categories', 'emailCategories', <String>[]),
        ('muted_in_app_event_classes', 'mutedInAppEventClasses', <String>[]),
        ('email_digest', 'emailDigest', 'off'),
        ('email_digest', 'emailDigest', 'daily'),
        ('clear_quiet_hours', 'quietHoursStart', true),
        ('clear_snooze', 'snoozeUntil', true),
      ]) {
        expectApplied(await c.write(notifications, {input: value}));
        expected = {
          ...expected,
          field: input.startsWith('clear_') ? null : value,
          if (input == 'clear_quiet_hours') 'quietHoursEnd': null,
        };
        expect(await c.preferences(), expected, reason: input);
        expect((await c.personal())['notifications'], expected, reason: input);
        expect(await c.viewer.rows('vote_user'), votes);
      }
      final changed = await c.appPreferences(
        'emailDigest: "weekly", locale: "en", lockScreenSafe: false',
      );
      expect(changed, {
        ...expected,
        'emailDigest': 'weekly',
        'locale': 'en',
        'lockScreenSafe': false,
      });
      expect((await c.personal())['notifications'], changed);
    },
  );

  test(
    'unknown values, invalid minutes and empty patches reject the whole update',
    () async {
      final c = fixture();
      await c.appPreferences(
        'quietHoursStart: 1200, quietHoursEnd: 480, emailDigest: "weekly", mutedInAppEventClasses: ["request_progress"]',
      );
      final before = await c.viewer.rows('notification_preference');
      expect(before, isNotEmpty);
      for (final args in <JsonObject>[
        {},
        for (final field in ['push_categories', 'email_categories'])
          {
            field: ['connections', 'unknown'],
            'locale': 'ru',
          },
        {
          'muted_in_app_event_classes': ['unknown'],
          'locale': 'ru',
        },
        {'email_digest': 'hourly', 'locale': 'ru'},
        for (final field in ['quiet_hours_start', 'quiet_hours_end'])
          for (final minute in [-1, 1440]) {field: minute, 'locale': 'ru'},
      ]) {
        expectInvalid(await c.write(notifications, args));
        expect(
          await c.viewer.rows('notification_preference'),
          before,
          reason: '$args',
        );
      }
    },
  );
});
