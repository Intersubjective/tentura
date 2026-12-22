@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../requests/mcp_fact_write_fixture.dart';

Future<void> main() => lifecycleTests('discussion_fact_quotes', (fixture) {
  test(
    'an empty agent post quotes the exact historical text in both readers across later corrections',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final fact = await revisedCard(room);
      final post = await member.apply(discussionPost, quoteFields(fact));
      final id = post['message_id']! as String;
      Future<void> check() async {
        final message = await member.appMessage(id);
        expect(message['viaAgent'], isTrue);
        expect(message['body'], isEmpty);
        expect(message['quotedFact'], {
          'factCardId': fact,
          'text': 'Original directions',
          'seq': 1,
        });
        final page = await member.who.read('tentura_discussion_read', {
          'scope': 'discussion',
          'request_id': room.id,
        });
        final item = jsonRows(page['items']).singleWhere((r) => r['id'] == id);
        expect(
          item['quotedFact'],
          allOf(
            containsPair('factCardId', fact),
            containsPair('seq', 1),
            containsPair('text', readText('Original directions')),
          ),
        );
      }

      await check();
      await member.appCorrect(fact, 2, 'Changed again');
      await check();
    },
  );

  test(
    'legacy create and edit keep the message_id response beside a new quoted post',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final fact = await room.pin('Trail');
      final created = await member.apply(discussionPost, {
        'scope': 'discussion',
        'body': 'Bring a map',
      });
      final id = created['message_id']! as String;
      expect(created, {'message_id': id});
      final edited = await member.apply(discussionPost, {
        'scope': 'discussion',
        'body': 'Bring two maps',
        'message_id': id,
      });
      expect(edited, created);
      final quoted = await member.apply(discussionPost, {
        ...quoteFields(fact),
        'body': 'This trail',
      });
      expect(quoted['message_id'], allOf(isA<String>(), isNotEmpty, isNot(id)));
      final message = await member.appMessage(id);
      expect(message['body'], 'Bring two maps');
      expect(message['quotedFact'], isNull);
    },
  );

  test(
    'incomplete, missing, removed, foreign and edit quotes never create or change a message',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final fact = await room.pin('Trail');
      final gone = await room.pin('Old trail');
      await room.remove(gone);
      final other = await FactRoom.create(fixture().api, owner: room.author);
      await other.invite(user: member.who.id);
      final foreign = await other.pin('Other trail');
      final edit = await member.apply(discussionPost, {
        'scope': 'discussion',
        'body': 'Keep this',
      });
      final before = await member.effects();
      for (final fields in [
        quoteFields(fact)..remove('quoted_fact_revision_seq'),
        quoteFields(fact)..remove('quoted_fact_id'),
        quoteFields(fact, seq: 42),
        quoteFields(gone),
        quoteFields(foreign),
        {...quoteFields(fact), 'message_id': edit['message_id']},
      ]) {
        expectInvalidWrite(
          await member.attempt(discussionPost, {...fields, 'body': 'Changed'}),
        );
        expect(await member.effects(), before, reason: '$fields');
      }
      final posted = await member.apply(discussionPost, {
        ...quoteFields(fact),
        'body': 'Changed',
      });
      expect(
        (await member.appMessage(
          posted['message_id']! as String,
        ))['quotedFact'],
        containsPair('seq', 1),
      );
    },
  );

  test(
    'even an author with Questions access cannot quote a Fact there or leak either text',
    () async {
      final room = await FactRoom.create(fixture().api);
      final author = await FactSession.open(room, asUser: room.author);
      const secrets = ['Private orchard question', 'Private orchard answer'];
      await author.question(secrets.first);
      final fact = await room.pin(secrets.last);
      final before = await author.effects();
      final fields = {...quoteFields(fact), 'body': 'See attached'};
      final response = await author.attempt(discussionPost, {
        ...fields,
        'scope': 'questions',
      });
      expectInvalidWrite(response);
      absent(response.body, secrets);
      expect(await author.effects(), before);
      final posted = await author.apply(discussionPost, fields);
      expect(
        (await author.appMessage(
          posted['message_id']! as String,
        ))['quotedFact'],
        containsPair('text', secrets.last),
      );
    },
  );
});
