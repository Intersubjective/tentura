@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_activity_fixture.dart';
import 'mcp_plan_write_fixture.dart' show PlanEditors;

Future<void> main() => registerGrantTests('activity_visibility', (fixture) {
  setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());
  for (final blocked in [false, true]) {
    test(
      '${blocked ? 'Blocking' : 'Withdrawing a share'} hides the Request even from previously issued continuations',
      () async {
        final api = fixture();
        final people = PeopleReadPgFixture(api);
        final room = await FactRoom.create(api);
        final user = await people.createUser('Recipient');
        await people.voteFor(room.author, user);
        await people.voteFor(user, room.author);
        await share(room.author, room.id, user);
        const privateText = 'Access only via the side entrance';
        final fact = await room.pin(privateText);
        await room.pin('$privateText after noon');
        await ageEvents(api, room.id);
        final viewer = await reader(api, user);
        expect(ids(await viewer.read(offersTool)), contains(room.id));
        expect(jsonEncode(await viewer.read(attentionTool)), contains(room.id));
        final tokens = <String, String>{};
        for (final tool in [activityTool, stateTool]) {
          final first = tool == activityTool
              ? await viewer.read(tool, {'request_id': room.id, 'limit': 1})
              : await viewer.section(room.id, 'activity', limit: 1);
          expect(items(first), hasLength(1));
          tokens[tool] = first['nextCursor']! as String;
        }
        if (blocked) {
          await getIt<UserBlockCase>().block(
            blockerId: room.author,
            blockedId: user,
            cascadeMode: 0,
            confirmTrustLoss: true,
          );
        } else {
          expect(
            await getIt<ForwardCase>().cancelRequestShare(
              beaconId: room.id,
              senderId: room.author,
              recipientId: user,
            ),
            isTrue,
          );
        }
        for (final MapEntry(key: tool, value: cursor) in tokens.entries) {
          final unknown = invalidParams(
            await viewer.call(tool, {'request_id': generateId('B')}),
          );
          for (final continuation in [false, true]) {
            final reply = await viewer.call(tool, {
              'request_id': room.id,
              if (tool == stateTool) 'expand': ['activity'],
              if (continuation)
                (tool == stateTool ? 'activity_cursor' : 'cursor'): cursor,
            });
            expect(invalidParams(reply), unknown);
          }
        }
        invalidParams(
          await viewer.call(activityTool, {
            'request_id': room.id,
            'view': 'receipts',
          }),
        );
        for (final tool in [workTool, offersTool, attentionTool]) {
          final page = await viewer.read(tool);
          for (final secret in [fact, privateText, 'Orchard']) {
            expect(jsonEncode(page), isNot(contains(secret)), reason: tool);
          }
          if (tool == attentionTool) {
            expect(jsonRows(page['outstanding']), isEmpty);
            // A recipient-safe notice may stay and keep its requestId, which
            // older clients read, but it leads nowhere and asks for nothing.
            for (final event in jsonRows(page['changes'])) {
              expect(event, containsPair('target', null));
              expect(event['obligation'], false);
              expect(event, isNot(contains('title')));
              if (event['excerpt'] case final JsonObject excerpt) {
                expect(excerpt, isNot(contains('text')));
              }
            }
          } else {
            // Neither a row nor a count for the hidden Request.
            expect(items(page), isEmpty);
            expect(page, containsPair('nextCursor', null));
          }
        }
      },
    );
  }

  test(
    'a removed helper keeps public events but loses room-only Facts and Plan activity',
    () async {
      final room = await PlanRoom.create(fixture());
      final viewer = await room.viewer(room.helper);
      final cards = FactRoom(room.api, room.id, room.author);
      final visible = await cards.pin('Public directions');
      final secret = await cards.pin('Private address', visibility: 1);
      final before = await viewer.appEvents(room.id);
      final hidden = before.where(
        (e) => e['visibility'] == BeaconActivityEventVisibilityBits.room,
      );
      expect(hidden, isNotEmpty);
      final page = await viewer.read(activityTool, {'request_id': room.id});
      expect(ids(page), before.map((e) => e['id']));
      expect(jsonEncode(page), contains(secret));
      await room.removeHelper();
      final public = await viewer.appEvents(room.id);
      expect(public, isNotEmpty);
      expect(
        public.map((e) => e['visibility']),
        everyElement(BeaconActivityEventVisibilityBits.public),
      );
      for (final after in [
        await viewer.read(activityTool, {'request_id': room.id}),
        await viewer.section(room.id, 'activity'),
      ]) {
        expect(ids(after), public.map((e) => e['id']));
        expect(jsonEncode(after), contains(visible));
        for (final value in [
          secret,
          'Private address',
          ...hidden.map((e) => e['id']),
        ]) {
          expect(jsonEncode(after), isNot(contains(value! as String)));
        }
      }
    },
  );
});
