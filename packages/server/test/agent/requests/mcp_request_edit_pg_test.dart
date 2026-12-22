@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/beacon_entity.dart';

import 'mcp_request_draft_pg_fixture.dart'
    show draftRequirements, windowTiming, deadlineTiming;
import 'mcp_request_lifecycle_fixture.dart';

JsonObject _fields(BeaconEntity row) => {
  'title': row.title,
  'description': row.description,
  'context': row.context,
  'tags': row.tags,
  'needs': row.needs,
  'primary_need': row.primaryNeedSlug,
  'start_at': row.startAt?.toUtc(),
  'end_at': row.endAt?.toUtc(),
  'deadline_date': row.deadlineDate,
  'lat': row.coordinates?.lat,
  'long': row.coordinates?.long,
  'address_label': row.addressLabel,
  'is_discoverable': row.isDiscoverable,
  'status': row.status,
};

Future<void> main() => lifecycleTests('edit', (fixture) {
  test(
    'each patch preserves other app fields and replaces needs and timing as groups',
    () async {
      final f = fixture();
      final id = await f.seed();
      final expected = _fields(await f.app(id));
      Future<void> patch(JsonObject fields, [JsonObject? stored]) async {
        await f.apply(editTool, id, fields: fields);
        expected.addAll(stored ?? fields);
        expect(_fields(await f.app(id)), expected, reason: 'patch $fields');
      }

      await patch({'context': 'Library garden'});
      await patch(
        {
          'tags': ['garden', 'books'],
        },
        {
          'tags': {'garden', 'books'},
        },
      );
      await patch({'lat': 52.5, 'long': 13.25, 'address_label': 'South gate'});
      await patch({'is_discoverable': !(expected['is_discoverable']! as bool)});
      await patch(draftRequirements, {
        'needs': {'transport', 'physical_help'},
        'primary_need': 'physical_help',
      });
      await patch(windowTiming, {
        'start_at': DateTime.parse(windowTiming['start_at']!),
        'end_at': DateTime.parse(windowTiming['end_at']!),
        'deadline_date': null,
      });
      await patch({'title': 'Carry the new shelves'});
      await patch({
        'description': 'Move the two shelves into the reading room.',
      });
      await patch(
        {
          'needs': ['writing'],
          'primary_need': 'writing',
        },
        {
          'needs': {'writing'},
          'primary_need': 'writing',
        },
      );
      await patch(deadlineTiming, {
        'start_at': null,
        'end_at': DateTime.parse(deadlineTiming['end_at']!),
        'deadline_date': DateTime.utc(2027, 3, 20),
      });
    },
  );
  for (final status in [...openFamily.values, BeaconStatus.reviewOpen]) {
    test(
      'a published ${status.name} Request accepts an author edit without transitioning',
      () async {
        final f = fixture();
        final id = await f.seed(status: status);
        final before = await f.data.epochs(id);
        await f.apply(editTool, id, fields: {'title': 'A new venue'});
        final app = await f.app(id);
        expect(app.title, 'A new venue');
        expect(app.status, status);
        expect(await f.data.epochs(id), before);
      },
    );
  }
  test(
    'a deadline edit notifies each current committer once even after retry',
    () async {
      final f = fixture();
      final id = await f.seed();
      final members = await f.data.admitCommitters(id, count: 2);
      await f.reader(id);
      final before = await f.author.rows('attention_occurrence');
      Future<JsonObject> edit() async => expectApplied(
        await f.send(editTool, id, fields: deadlineTiming, key: 'new-date'),
      );
      final first = await edit();
      expect(await edit(), first);
      final recipients = await f.api.oauth.query(
        '''
SELECT r.account_id FROM public.attention_occurrence o
JOIN public.attention_occurrence_recipient r ON o.id=r.occurrence_id
WHERE o.actor_user_id=@owner AND o.source_event_key LIKE 'deadline_changed:%'
''',
        {'owner': f.author.id},
      );
      expect(recipients.map((row) => row.single), unorderedEquals(members));
      expect(await f.author.rows('attention_occurrence'), isNot(before));
    },
  );
  test(
    'invalid groups, another author and terminal statuses reject even the valid part of a patch',
    () async {
      final f = fixture();
      final id = await f.seed();
      const title = {'title': 'Do not persist'};
      await f.denied(
        editTool,
        id,
        fields: {...title, ...windowTiming, 'deadline_date': '2027-03-06'},
      );
      await f.denied(
        editTool,
        id,
        fields: {
          ...title,
          'needs': ['teleportation'],
          'primary_need': 'teleportation',
        },
      );
      await f.denied(editTool, id, fields: title, caller: await f.reader(id));
      for (final status in [
        BeaconStatus.closed,
        BeaconStatus.cancelled,
        BeaconStatus.deleted,
      ]) {
        await f.denied(editTool, await f.seed(status: status), fields: title);
      }
    },
  );
});
