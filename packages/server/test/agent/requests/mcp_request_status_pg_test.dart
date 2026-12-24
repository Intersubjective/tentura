@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_request_lifecycle_fixture.dart';

// request_state requires status but does not enumerate its values. Its
// existing read vocabulary (also advertised by request_search.status) is
// distinct from the snake_case arguments of the write tools.
const _readStatus = {
  'open': 'open',
  'needs_more_help': 'needsMoreHelp',
  'enough_help': 'enoughHelp',
};

Future<void> main() => lifecycleTests('status', (fixture) {
  test('a reader cannot change the help status', () async {
    final f = fixture();
    final id = await f.seed();
    await f.denied(
      statusTool,
      id,
      fields: {'status': 'needs_more_help'},
      caller: await f.reader(id),
    );
  });
  for (final from in openFamily.values) {
    test(
      'from ${from.name} every open-family destination is visible and a repeat emits nothing',
      () async {
        final f = fixture();
        for (final entry in openFamily.entries) {
          final id = await f.seed(status: from);
          final helper = (await f.data.admitCommitters(id, count: 1)).single;
          expect((await f.data.row(id))['status'], from.smallintValue);
          final fields = {'status': entry.key};
          final before = await f.effects();
          await f.apply(statusTool, id, fields: fields);
          expect((await f.state(id))['status'], _readStatus[entry.key]!);
          expect((await f.data.row(id))['status'], entry.value.smallintValue);
          final after = await f.effects();
          if (from == entry.value) {
            expect(after, before);
          } else {
            final changes = await f.api.oauth.query(
              '''
SELECT (diff->>'fromStatus')::int, (diff->>'toStatus')::int
FROM public.beacon_activity_event
WHERE beacon_id=@id AND actor_id=@actor AND (diff->>'toStatus')::int=@target
''',
              {
                'id': id,
                'actor': f.author.id,
                'target': entry.value.smallintValue,
              },
            );
            expect(changes, hasLength(1));
            expect(changes.single, [
              from.smallintValue,
              entry.value.smallintValue,
            ]);
            // Every transition has its own newly admitted helper. Count their
            // actual notification, not any unrelated change in the snapshot.
            final notices = await f.api.oauth.query(
              '''
SELECT o.id FROM public.attention_occurrence o
JOIN public.attention_occurrence_recipient r ON r.occurrence_id=o.id
WHERE o.actor_user_id=@actor AND r.account_id=@helper
  AND o.event_type='requestStatusChanged'
''',
              {'actor': f.author.id, 'helper': helper},
            );
            expect(notices, hasLength(1));
          }
          await f.apply(statusTool, id, fields: fields);
          expect(await f.effects(), after);
        }
      },
    );
  }
  for (final from in [
    BeaconStatus.reviewOpen,
    BeaconStatus.closed,
    BeaconStatus.cancelled,
    BeaconStatus.deleted,
  ]) {
    test('no status selection reopens a ${from.name} Request', () async {
      final f = fixture();
      final id = await f.seed(status: from);
      for (final target in openFamily.keys) {
        await f.denied(statusTool, id, fields: {'status': target});
        expect(
          (await f.data.row(id))['status'],
          from.smallintValue,
          reason: target,
        );
      }
    });
  }
});
