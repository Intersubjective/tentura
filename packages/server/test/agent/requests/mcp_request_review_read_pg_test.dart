@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
import '../mcp/mcp_people_read_pg_fixture.dart' show readText;
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_request_review_fixture.dart';

Future<void> main() => lifecycleTests('review_read', (fixture) {
  test(
    'the author, voter and former helper see only their own Final check projection',
    () async {
      final r = await Review.open(fixture(), departure: 'voluntary');
      expect(
        await r.mutate(
          r.author,
          'closureSaveOutcome',
          'helperId: "${r.a.id}", outcome: done',
        ),
        isTrue,
      );
      expect(
        await r.mutate(r.author, 'closureSaveStory', 'body: "$story"'),
        isTrue,
      );
      expect(
        await r.mutate(
          r.author,
          'closureSaveAuthorSplit',
          'split: [{helperId: "${r.a.id}", pct: 60},{helperId: "${r.b.id}", pct: 40}]',
        ),
        isTrue,
      );
      final beforeDraft = await r.read(r.author);
      await r.mutate(
        r.a,
        'closureToggleSupport',
        'targetId: "${r.b.id}", on: true',
        '{ released }',
      );
      expect((await r.state(r.a))['mySupport'], [r.b.id]);
      expect(
        await r.read(r.author),
        beforeDraft,
        reason: 'A private draft must not change the author projection',
      );
      expect(
        await r.mutate(
          r.a,
          'closureSetMark',
          'targetId: "${r.c.id}", on: true',
        ),
        isTrue,
      );
      for (final (viewer, role) in [
        (r.author, 'author'),
        (r.a, 'voter'),
        (r.c, 'member'),
      ]) {
        final expected = await r.state(viewer);
        expect(expected['role'], role);
        if (viewer != r.author) expect(await r.result(viewer), isNull);
        final before = await r.snapshot(viewer);
        final actual = await r.read(viewer);
        expect(await r.snapshot(viewer), before);
        for (final key in ['epoch', 'status', 'role', 'closesAt', 'myMarks']) {
          expect(
            actual,
            containsPair(key, expected[key]),
            reason: '$role: $key',
          );
        }
        expect(actual, containsPair('result', isNull));
        final members = jsonRows(actual['members']);
        expect(
          members.map((m) => m['id']),
          unorderedEquals(r.helpers.map((h) => h.id)),
        );
        for (final member in jsonRows(expected['members'])) {
          final seen = members.singleWhere((m) => m['id'] == member['id']);
          expect(
            seen['displayName'],
            readText(member['displayName']! as String),
          );
          for (final key in ['avatarId', 'notInRequest']) {
            expect(seen[key], member[key], reason: '$role: $key');
          }
          if (member['offerText'] case final String text when text.isNotEmpty) {
            expect(seen['offerText'], readText(text));
          } else {
            expect(seen['offerText'], anyOf(isNull, '', readText('')));
          }
          if (viewer == r.author) {
            expect(seen['departure'], member['departure']);
          } else {
            expect(seen, isNot(contains('departure')));
          }
        }
        expectNoOtherBallots(actual);
        if (viewer == r.author) {
          for (final key in ['canCloseNow', 'canReopen']) {
            expect(actual[key], expected[key]);
          }
          for (final key in ['outcomes', 'split']) {
            expect(
              jsonRows(actual[key]),
              unorderedEquals(jsonRows(expected[key])),
            );
          }
          expect(actual['story'], readText(story));
        } else {
          expect(jsonEncode(actual), isNot(contains(story)));
          for (final key in [
            'outcomes',
            'split',
            'canCloseNow',
            'canReopen',
            'story',
          ]) {
            expect(actual, isNot(contains(key)));
          }
        }
        if (viewer == r.a) {
          expect(actual['mySupport'], [r.b.id]);
          expect(actual['mySupport'], expected['mySupport']);
          expect(actual['inCalcText'], 'notCounted');
          expect(actual['myMarks'], [r.c.id]);
        } else {
          expect(actual['myMarks'], isEmpty);
        }
      }
    },
  );

  test(
    'unknown, absent, outsider and app-blocked reviews share one non-disclosing refusal',
    () async {
      final r = await Review.open(fixture());
      final outsider = await r.f.reader(r.id);
      final none = await r.f.seed();
      expect((await r.read(r.a))['role'], 'voter');
      await r.f.api.expectMutationSuccess(
        r.author.jwt,
        'mutation { userBlock(objectId: "${r.a.id}") }',
        'userBlock',
      );
      final blocked = await r.f.api.graphqlBody(
        r.a.jwt,
        '{ closureState(beaconId:"${r.id}"){ epoch } }',
      );
      expect(blocked['errors'], isNotEmpty);
      Future<JsonObject> denied(KnowledgeViewer who, String id) async {
        final response = await who.call(reviewTool, {'request_id': id});
        expectMcpRefusal(response, 'request_unavailable');
        return requireResult(response);
      }

      final before = await r.snapshot(r.author);
      final unknown = await denied(r.author, generateId('B'));
      final text = jsonEncode(unknown);
      for (final secret in [
        'epoch',
        'member',
        'count',
        'status',
        r.a.id,
        r.b.id,
        r.c.id,
      ]) {
        expect(text, isNot(contains(secret)));
      }
      expect(await denied(r.author, none), unknown);
      expect(await denied(outsider, r.id), unknown);
      expect(await denied(r.a, r.id), unknown);
      expect(await r.snapshot(r.author), before);
    },
  );
}, lastInclusiveVersion: '0436');
