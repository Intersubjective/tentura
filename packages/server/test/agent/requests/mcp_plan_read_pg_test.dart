@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_plan_fixture.dart';

const _head = [
  'revisionSeq',
  'changeSeq',
  'lastEditedById',
  'lastEditedAt',
  'editable',
  'tickable',
  'members',
  'viewerPending',
  'names',
];
const _step = [
  'id',
  'index',
  'title',
  'description',
  'assigneeId',
  'startAt',
  'endAt',
  'doneAt',
  'doneById',
  'assigneeAckPending',
];

void _expectCurrent(JsonObject result, JsonObject app) {
  expectProjection(result, app, _head);
  final expected = jsonRows(app['steps']);
  final actual = jsonRows(result['steps']);
  expect(actual, hasLength(expected.length));
  for (final (i, step) in expected.indexed) {
    expectProjection(actual[i], step, _step);
  }
}

/// A second, unwrapped copy (for example in a summary) is still unsafe.
void _expectNoBareTitle(Object? value) {
  if (value is JsonObject) {
    for (final MapEntry(:key, value: child) in value.entries) {
      if (key == 'text' && child is String && child.contains(plainTitle)) {
        expect(value, planText(child));
      } else {
        _expectNoBareTitle(child);
      }
    }
  } else if (value is List<Object?>) {
    value.forEach(_expectNoBareTitle);
  } else if (value is String) {
    expect(value, isNot(contains(plainTitle)));
  }
}

Future<void> main() => registerGrantTests('plan_read', (fixture) {
  for (final role in ['author', 'steward', 'helper', 'member']) {
    test(
      '$role sees the same Plan, pending changes and ordered steps as the app',
      () async {
        final room = await PlanRoom.create(fixture());
        final viewer = await room.viewer(switch (role) {
          'author' => room.author,
          'steward' => await room.offer.steward(),
          'helper' => room.helper,
          _ => room.member,
        });
        final app = await viewer.appPlan(room.id);
        expect(app['revisionSeq'], 1);
        expect(jsonRows(app['steps']).map((s) => s['id']), [
          room.a.id,
          room.b.id,
        ]);
        if (role == 'author') expect(app['viewerPending'], isNull);
        if (role == 'helper') {
          final pending = app['viewerPending']! as JsonObject;
          expect(pending['fromSeq'], 1);
          expect(pending['headSeq'], 1);
          expect(jsonRows(pending['changes']).single['stepId'], room.a.id);
        }
        _expectCurrent(await viewer.plan(room.id), app);
      },
    );
  }

  test(
    'an unwritten Plan has revision zero, no steps and no obligations',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 0);
      final reader = await room.viewer(room.helper);
      final state = await reader.read('tentura_request_state', {
        'request_id': room.id,
        'expand': ['obligations'],
      });
      expect(state['obligations'], {
        'items': <JsonObject>[],
        'nextCursor': null,
      });
      final app = await reader.appPlan(room.id);
      expect(app['revisionSeq'], 0);
      expect(app['steps'], isEmpty);
      _expectCurrent(await reader.plan(room.id), app);
    },
  );

  test(
    'ticking a timed step changes execution but not revision or the untimed successor',
    () async {
      final room = await PlanRoom.create(fixture());
      await room.tick();
      final reader = await room.viewer(room.helper);
      final app = await reader.appPlan(room.id);
      final steps = jsonRows(app['steps']);
      expect(app['revisionSeq'], 1);
      expect(
        steps.first,
        allOf(
          containsPair('index', 1),
          containsPair('id', room.a.id),
          containsPair('assigneeId', room.helper),
          containsPair('doneById', room.helper),
          containsPair('doneAt', isNotNull),
          containsPair('startAt', '2020-01-10T09:00:00.000Z'),
          containsPair('endAt', '2020-01-10T10:00:00.000Z'),
        ),
      );
      expect(
        steps.last,
        allOf(
          containsPair('index', 2),
          containsPair('id', room.b.id),
          containsPair('assigneeId', room.member),
          containsPair('startAt', null),
          containsPair('endAt', null),
          containsPair('doneAt', null),
          containsPair('doneById', null),
        ),
      );
      _expectCurrent(await reader.plan(room.id), app);
      final single = await reader.plan(room.id, step: room.a.id);
      expectProjection(jsonRows(single['steps']).single, steps.first, _step);
    },
  );

  test(
    'reading current, history and detail never acknowledges or settles pending work',
    () async {
      final room = await PlanRoom.create(fixture());
      final reader = await room.viewer(room.helper);
      final app = await reader.appPlan(room.id);
      expect(app['viewerPending'], isNotNull);
      Future<JsonObject> effects() async => {
        for (final table in [
          'beacon_plan',
          'beacon_plan_member',
          'notification_outbox',
        ])
          table: await reader.rows(table),
      };
      Future<List<JsonObject>> receipts() async => [
        for (final row in await room.api.oauth.query(
          '''
SELECT o.id, e.event_type, o.seen_at, o.settlement_kind, o.settled_at,
       o.settled_by_user_id, o.settled_by_occurrence_id
FROM public.notification_outbox o
JOIN public.attention_occurrence e ON e.id = o.occurrence_id
WHERE o.beacon_id = @request AND o.account_id = @helper AND o.requires_action
ORDER BY o.id
''',
          {'request': room.id, 'helper': room.helper},
        ))
          row.toColumnMap(),
      ];
      final before = await effects();
      for (final table in before.values) {
        expect(table, isNotEmpty);
      }
      final initialReceipts = await receipts();
      final appReceipts = await reader.appReceipts(room.id);
      expect(
        appReceipts,
        contains(
          allOf(
            containsPair('presentationKey', 'plan_change_pending'),
            containsPair('requiresAction', true),
            containsPair('seenAt', null),
            containsPair('settlementKind', null),
            containsPair('settledAt', null),
          ),
        ),
      );
      expect(
        initialReceipts,
        contains(
          allOf(
            containsPair('event_type', 'planChangePending'),
            containsPair('seen_at', null),
            containsPair('settlement_kind', null),
          ),
        ),
      );
      Future<void> expectUnchanged() async {
        expect(await reader.appReceipts(room.id), appReceipts);
        expect(await receipts(), initialReceipts);
        expect(await effects(), before);
        final after = await reader.appPlan(room.id);
        expect(after['viewerPending'], app['viewerPending']);
        expect(after['changeSeq'], app['changeSeq']);
        expect(after, app);
      }

      for (var i = 0; i < 2; i++) {
        final current = await reader.plan(room.id);
        _expectCurrent(current, app);
        await expectUnchanged();
        final history = await reader.history(room.id);
        expect(jsonRows(history['items']).single['seq'], 1);
        await expectUnchanged();
        final detail = await reader.detail(room.id, 1);
        expect(detail['seq'], 1);
        expect(jsonRows(detail['steps']).first['id'], room.a.id);
        await expectUnchanged();
      }
    },
  );

  test(
    'titles, descriptions, names, comments and nested change titles are attributed untrusted text',
    () async {
      final room = await PlanRoom.create(fixture());
      final reader = await room.viewer(room.helper);
      final draft = await reader.plan(room.id);
      expect(jsonRows(draft['steps']).first['title'], planText(originalTitle));
      _expectNoBareTitle(draft);
      await room.save(2);
      final history = await reader.appPlan(
        room.id,
        field: 'beaconPlanRevisions',
      );
      final current = await reader.appPlan(room.id);
      expect(history['names'], isNotEmpty);
      expect(current['names'], isNotEmpty);
      final appRevisions = jsonRows(history['items']);
      expect(appRevisions, hasLength(2));
      final page = await reader.history(room.id);
      final revisions = jsonRows(page['items']);
      expect(revisions, hasLength(appRevisions.length));
      for (final (i, revision) in revisions.indexed) {
        expect(revision['comment'], planText(revisionComment));
        final expected = jsonRows(appRevisions[i]['changes']);
        final changes = jsonRows(revision['changes']);
        expect(changes, isNotEmpty);
        expect(changes, hasLength(expected.length));
        for (final (j, change) in changes.indexed) {
          expect(change['title'], planText(expected[j]['title']! as String));
          if (expected[j]['fromTitle'] case final String previous) {
            expect(change['fromTitle'], planText(previous));
          }
        }
      }
      expectProjection(page, history, ['items', 'names']);
      final plan = await reader.plan(room.id);
      _expectCurrent(plan, current);
      final snapshot = await reader.detail(room.id, 1);
      [plan, page, snapshot].forEach(_expectNoBareTitle);
      expect(
        jsonRows(snapshot['steps']).first['title'],
        planText(originalTitle),
      );
      expect(
        jsonRows(snapshot['steps']).first['description'],
        planText(room.a.description),
      );
    },
  );
});
