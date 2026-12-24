@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/plan_attention_repository_port.dart';

import '../requests/mcp_activity_fixture.dart';

Future<void> main() => registerGrantTests('plan_obligations', (fixture) {
  registerActivityObligations(fixture);

  test(
    'an unwritten Plan has empty obligation pages for the author, helper and member until assignment',
    () async {
      final room = await PlanRoom.create(fixture(), revisions: 0);
      final readers = [
        for (final user in [room.author, room.helper, room.member])
          await room.viewer(user),
      ];
      Future<Object?> obligations(KnowledgeViewer reader) async {
        final state = await reader.read('tentura_request_state', {
          'request_id': room.id,
          'expand': ['obligations'],
        });
        return state['obligations'];
      }

      for (final reader in readers) {
        final plan = await reader.appPlan(room.id);
        expect(plan['revisionSeq'], 0);
        expect(plan['steps'], isEmpty);
        expect(await obligations(reader), {
          'items': <JsonObject>[],
          'nextCursor': null,
        }, reason: reader.id);
      }
      await room.save(1);
      for (final reader in readers) {
        final page = await obligations(reader) as JsonObject?;
        expect(page, containsPair('nextCursor', null));
        final rows = jsonRows(page!['items']);
        expect(
          rows.map((row) => (row['kind'], row['stepId'])),
          unorderedEquals([
            if (reader.id != room.author) ('planChangePending', null),
            if (reader.id == room.helper) ('planStepDue', room.a.id),
          ]),
          reason: reader.id,
        );
      }
    },
  );

  for (final ticked in [false, true]) {
    test(
      'Request state pages only the viewer’s live obligations ${ticked ? 'after' : 'before'} handoff',
      () async {
        final room = await PlanRoom.create(fixture());
        if (ticked) await room.tick();
        final live = await getIt<PlanAttentionRepositoryPort>().liveObligations(
          room.id,
        );
        final expected = {
          room.author: <(String, String?)>[],
          room.helper: [
            ('planChangePending', null),
            if (!ticked) ('planStepDue', room.a.id),
          ],
          room.member: [
            ('planChangePending', null),
            if (ticked) ('planStepTurn', room.b.id),
          ],
        };
        final helper = await room.viewer(room.helper);
        final plan = await helper.appPlan(room.id);
        expect(plan['viewerPending'], containsPair('fromSeq', 1));
        for (final MapEntry(key: user, value: due) in expected.entries) {
          expect(
            live
                .where((r) => r.accountId == user)
                .map((r) => (r.eventType.name, r.stepId)),
            unorderedEquals(due),
          );
        }
        final viewers = [
          for (final user in expected.keys)
            if (user == room.helper) helper else await room.viewer(user),
        ];
        final appPages = <String, List<(String?, Object?)>>{};
        for (final reader in viewers) {
          final user = reader.id;
          final due = expected[user]!;
          final receipts = await reader.appReceipts(room.id);
          const kinds = {
            'plan_step_due': 'planStepDue',
            'plan_step_turn': 'planStepTurn',
            'plan_change_pending': 'planChangePending',
          };
          final appObligations = [
            for (final receipt in receipts)
              if (receipt['requiresAction'] == true &&
                  receipt['settlementKind'] == null &&
                  kinds.containsKey(receipt['presentationKey']))
                (
                  kinds[receipt['presentationKey']],
                  receipt['coordinationItemId'],
                ),
          ];
          expect(appObligations, unorderedEquals(due), reason: user);
          appPages[user] = appObligations;
        }
        for (final reader in viewers) {
          final user = reader.id;
          final due = appPages[user]!;
          Future<JsonObject> page({String? cursor, int? limit}) async {
            final result = await reader.read('tentura_request_state', {
              'request_id': room.id,
              'expand': ['obligations'],
              'obligations_limit': ?limit,
              'obligations_cursor': ?cursor,
            });
            return result['obligations']! as JsonObject;
          }

          final all = await page();
          final rows = jsonRows(all['items']);
          expect(all, containsPair('nextCursor', null));
          for (final row in rows) {
            expect(row, contains('stepId'));
          }
          expect(rows, hasLength(due.length), reason: user);
          expect(
            rows.map((row) => (row['kind'], row['stepId'])),
            unorderedEquals(due),
            reason: user,
          );
          if (due.length == 2) {
            final first = await page(limit: 1);
            expect(first['items'], [rows.first]);
            final last = await page(limit: 1, cursor: more(first));
            expect(last, {
              'items': [rows.last],
              'nextCursor': null,
            });
          }
        }
      },
    );
  }
});

void registerActivityObligations(McpPgFixture Function() fixture) {
  test(
    'the author sees just the pending admission until accepting it',
    () async {
      final offer = await AdmissionOffer.create(fixture(), foreign: true);
      final author = await reader(fixture(), offer.author);
      final pending = items(
        await author.section(offer.id, 'obligations'),
      ).single;
      expect(pending['kind'], 'helpOfferSubmitted');
      expect(pending, containsPair('stepId', null));
      expect(
        pending['target'],
        destination(offer.id, 'participant', offer.helper),
      );
      await accept(offer);
      expect(items(await author.section(offer.id, 'obligations')), isEmpty);
    },
  );

  test(
    'assigned step and Plan acknowledgement stay distinct and exclude notices',
    () async {
      final room = await PlanRoom.create(fixture());
      final member = await room.viewer(room.helper);
      final obligations = items(await member.section(room.id, 'obligations'));
      expect(
        obligations.map((o) => o['kind']),
        unorderedEquals(['planStepDue', 'planChangePending']),
      );
      final due = obligations.singleWhere((o) => o['kind'] == 'planStepDue');
      expect(due['stepId'], room.a.id);
      expect(due['target'], destination(room.id, 'planStep', room.a.id));
      expect(
        obligations.singleWhere(
          (o) => o['kind'] == 'planChangePending',
        )['target'],
        destination(room.id, 'plan', room.id),
      );
    },
  );
}
