@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_cooperation_fixture.dart';

String _date(int days) => DateTime.timestamp()
    .add(Duration(days: days))
    .toIso8601String()
    .substring(0, 10);

Future<void> main() => controlTests('availability', (fixture) {
  test(
    'limiting, pausing at both UTC bounds and resuming match what the app stores and shows',
    () async {
      final c = fixture();
      final twin = await c.person('App user');
      final invitation = await c.invitation();
      Future<JsonObject> stored(String user) async =>
          (await c.data.mcp.oauth.query(
            '''
SELECT is_limited AS "isLimited", resume_on::text AS "resumeOn"
FROM public.user_availability WHERE user_id=@user
''',
            {'user': user},
          )).single.toColumnMap();
      final votes = await c.viewer.rows('vote_user');
      Future<void> check(
        JsonObject args,
        String mutation,
        String? resume,
      ) async {
        expect(await c.mutate(mutation, user: twin), isTrue);
        expectApplied(await c.write(availability, args));
        final expected = await stored(twin);
        expect(expected, {'isLimited': true, 'resumeOn': resume});
        expect(await stored(c.owner), expected);
        expect(await c.appAvailability(invitation, twin), expected);
        expect((await c.personal())['availability'], expected);
        expect(await c.viewer.rows('vote_user'), votes);
      }

      await check(
        {'action': 'set_limited', 'is_limited': true},
        'userAvailabilitySetLimited(isLimited: true)',
        null,
      );
      for (final date in [_date(1), _date(90)]) {
        await check(
          {'action': 'pause', 'resume_on': date},
          'userAvailabilityPause(resumeOn: "$date")',
          date,
        );
      }
      await check({'action': 'resume'}, 'userAvailabilityResume', null);
      final date = _date(10);
      await c.mutate('userAvailabilityPause(resumeOn: "$date")');
      await c.mutate('userAvailabilitySetLimited(isLimited: false)');
      expect((await c.personal())['availability'], {
        'isLimited': false,
        'resumeOn': date,
      });
      await c.mutate('userAvailabilityResume');
      expect((await c.personal())['availability'], {
        'isLimited': false,
        'resumeOn': null,
      });
    },
  );

  test(
    'resuming a limited, paused account clears only the return date',
    () async {
      final c = fixture();
      final date = _date(7);
      final guest = await c.person('Guest');
      final invitation = await c.invitation();
      Future<void> check(String? resumeOn) async {
        final row = (await c.data.mcp.oauth.query(
          'SELECT is_limited, resume_on::text FROM public.user_availability WHERE user_id=@id',
          {'id': c.owner},
        )).single;
        expect(row.toList(), [true, resumeOn]);
        final expected = {'isLimited': true, 'resumeOn': resumeOn};
        expect((await c.personal())['availability'], expected);
        expect(await c.appAvailability(invitation, guest), expected);
      }

      expectApplied(
        await c.write(availability, {
          'action': 'set_limited',
          'is_limited': true,
        }),
      );
      await check(null);
      expectApplied(
        await c.write(availability, {'action': 'pause', 'resume_on': date}),
      );
      await check(date);
      expectApplied(await c.write(availability, {'action': 'resume'}));
      await check(null);
    },
  );

  test(
    'out-of-window dates and mixed or incomplete actions never alter a pause',
    () async {
      final c = fixture();
      await c.mutate('userAvailabilityPause(resumeOn: "${_date(5)}")');
      final before = await c.viewer.rows('user_availability');
      expect(before, isNotEmpty);
      for (final args in <JsonObject>[
        for (final value in [_date(0), _date(91), 'not-a-date', '2026-02-31'])
          {'action': 'pause', 'resume_on': value},
        {},
        {'is_limited': true},
        {'action': 'set_limited'},
        {'action': 'pause'},
        {'action': 'pause', 'resume_on': _date(2), 'is_limited': false},
        {'action': 'set_limited', 'is_limited': true, 'resume_on': _date(2)},
        {'action': 'resume', 'resume_on': _date(3)},
        {'action': 'resume', 'is_limited': false},
      ]) {
        expectInvalid(await c.write(availability, args));
        expect(
          await c.viewer.rows('user_availability'),
          before,
          reason: '$args',
        );
      }
    },
  );
});
