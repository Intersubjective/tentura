@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_request_reuse_fixture.dart';

const _text = 'Someone should take the piano separately';

Future<String> _say(String request, String author, String text) async =>
    (await getIt<BeaconRoomCase>().createMessage(
          beaconId: request,
          userId: author,
          body: text,
        ))['id']!
        as String;

Future<List<JsonObject>> _notices(Lifecycle f, String parent) async => [
  for (final row in await f.api.oauth.query(
    '''
SELECT id, system_payload->>'childBeaconId' AS child,
       system_payload->>'sourceMessageId' AS source
FROM public.beacon_room_message
WHERE beacon_id = @id AND system_payload->>'kind' = 'childCreated'
''',
    {'id': parent},
  ))
    row.toColumnMap(),
];

Future<void> main() => lifecycleTests('child_promotion', (fixture) {
  test(
    'an admitted helper reads the message the app would promote',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final helper = await admitWriter(f, parent);
      final reader = await writer(f.api, helper.id, scopes: ['tentura.read']);
      final message = await _say(parent, f.author.id, _text);
      final app =
          (await reader.graph('beaconPromotionSource', '''
beaconPromotionSource(parentBeaconId: "$parent", sourceMessageId: "$message") {
  sourceBeaconId sourceMessageId textPreview author { id displayName }
}'''))!
              as JsonObject;
      expect(app['textPreview'], _text);
      final source = await reader.read(promotionSourceTool, {
        'request_id': parent,
        'message_id': message,
      });
      expect(source['sourceMessageId'], message);
      final author = app['author']! as JsonObject;
      expect(author['id'], f.author.id);
      expect(
        source['textPreview'],
        readText(_text, by: 'other', author: author['displayName']! as String),
      );
      final person = source['author']! as JsonObject;
      expect(person['id'], author['id']);
      expect(
        person['displayName'],
        readText(author['displayName']! as String),
      );
    },
  );

  test(
    'a child started from a message takes its text, and publishing it links one notice to that message',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final helper = await admitWriter(f, parent);
      final message = await _say(parent, f.author.id, _text);
      final args = {...childInput(parent), 'source_message_id': message};
      final messages = await helper.rows('beacon_room_message');
      final child = (await helper.createDraft(args))['request_id']! as String;
      final draft = await helper.childInApp(child);
      expect(draft.status, BeaconStatus.draft);
      expect(draft.parentBeaconId, parent);
      expect(draft.title, args['title']);
      expect(draft.description, _text);
      expect(await f.author.canSee(child), isFalse);
      expect(await helper.rows('beacon_room_message'), messages);
      expect((await helper.createDraft(args))['request_id'], child);
      expectMcpRefusal(
        await helper.call(createChildTool, childInput(parent)),
        'operation_id_reused',
      );

      await helper.publishChild(child);
      await helper.publishChild(child);
      expect((await helper.childInApp(child)).description, _text);
      final notice = (await _notices(f, parent)).single;
      expect(notice['child'], child);
      expect(notice['source'], message);
    },
  );

  test(
    'a second child of an already published message is refused and stays a draft',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final helper = await admitWriter(f, parent);
      final message = await _say(parent, f.author.id, _text);
      Future<String> prepare(String operation) async =>
          (await helper.createDraft({
                ...childInput(parent, operation: operation),
                'source_message_id': message,
              }))['request_id']!
              as String;
      final first = await prepare('first-child');
      final second = await prepare('second-child');
      await helper.publishChild(first);
      final notices = await _notices(f, parent);
      expect(notices.single['child'], first);

      final refused = await helper.call(publishTool, {
        'request_id': second,
        'operation_id': 'publish-second',
      });
      expectMcpRefusal(refused, 'source_already_promoted');
      expect(refused.body, isNot(contains(_text)));
      expect((await helper.childInApp(second)).status, BeaconStatus.draft);
      expect(await _notices(f, parent), notices);
    },
  );

  test(
    'without admission, or with an unknown, system or foreign message, both tools refuse alike and save no draft',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final helper = await admitWriter(f, parent);
      final outsider = await f.reader(parent);
      expect(await outsider.canSee(parent), isTrue);
      final message = await _say(parent, f.author.id, _text);
      final foreign = await _say(
        await f.seed(),
        f.author.id,
        'The spare key is under the mat',
      );
      // A real system message: the notice of another published child.
      await helper.publishChild(
        await helper.draftUnder(parent, operation: 'first-child'),
      );
      final system = (await _notices(f, parent)).single['id']! as String;
      final before = await workEffects(f);
      final refusals = <String, JsonObject>{};
      for (final (viewer, target) in [
        (helper, generateId('R')),
        (outsider, message),
        (helper, system),
        (helper, foreign),
      ]) {
        for (final (tool, args) in [
          (promotionSourceTool, {'request_id': parent, 'message_id': target}),
          (
            createChildTool,
            {
              ...childInput(parent, operation: 'promote-$target'),
              'source_message_id': target,
            },
          ),
        ]) {
          final response = await viewer.call(tool, args);
          expectMcpRefusal(response, 'request_unavailable');
          for (final secret in [
            _text,
            'The spare key is under the mat',
            target,
          ]) {
            expect(response.body, isNot(contains(secret)));
          }
          final result = requireResult(response);
          expect(result, refusals.putIfAbsent(tool, () => result));
          expect(await workEffects(f), before, reason: '$tool $target');
        }
      }
    },
  );
});
