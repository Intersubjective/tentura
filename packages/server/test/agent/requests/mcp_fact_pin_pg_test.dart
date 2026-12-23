@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'mcp_fact_write_fixture.dart';
import 'mcp_request_lifecycle_fixture.dart' show writer;

Future<void> main() => lifecycleTests('fact_pinning', (fixture) {
  for (final post in [false, true]) {
    test(
      'an admitted member pins revision one in ${post ? 'Post Chat with discussion-only visibility' : 'a Request with the selected visibility'}',
      () async {
        final room = await FactRoom.create(fixture().api, post: post);
        final member = FactSession(
          room,
          await writer(
            room.api,
            await room.invite(),
            scopes: ['discussions.write'],
          ),
        );
        for (final visibility in [0, 1]) {
          final text = 'Gate $visibility';
          final result = await member.apply(
            pinFact,
            pinFields(text, visibility: visibility),
          );
          expect(result['fact_id'], isNotEmpty);
          final row = await member.card(result['fact_id']! as String);
          expect(row['revisionSeq'], 1);
          expect(row['visibility'], post ? 1 : visibility);
          expect(row['factText'], text);
          expect(row['pinnedBy'], member.who.id);
        }
        expect(await room.appList(member.who), hasLength(2));
      },
    );
  }

  test(
    'a message pin carries the source files and link and a second pin identifies the live card',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final message = await member.message('Trail map and route', files: true);
      final fields = pinFields('Trail documents', source: message);
      final id = (await member.apply(pinFact, fields))['fact_id']! as String;
      final row = (await room.appList(member.who)).single;
      expect(row['id'], id);
      expect(row['revisionSeq'], 1);
      expect(row['factText'], 'Trail documents');
      expect((await member.appMessage(message))['linkedFactCardId'], id);
      final files = appFiles(row);
      expect(
        files.map((file) => file['fileName']),
        unorderedEquals(factFiles.keys),
      );
      for (final file in files) {
        final bytes = await member.who.read(attachmentRead, {
          'attachment_id': file['id'],
        });
        expect(bytes['base64'], base64Encode(factFiles[file['fileName']]!));
      }
      final before = await member.effects();
      final duplicate = expectMcpRefusal(
        await member.attempt(pinFact, fields),
        'already_pinned',
      );
      expect(duplicate['fact_id'], id);
      expect(await member.effects(), before);
    },
  );

  test(
    'blank text and missing or foreign message sources create no card',
    () async {
      final room = await FactRoom.create(fixture().api);
      final member = await FactSession.open(room);
      final other = await FactRoom.create(fixture().api, owner: room.author);
      await other.invite(user: member.who.id);
      final foreign = await FactSession(
        other,
        member.who,
      ).message('Foreign route');
      final before = await member.effects();
      for (final fields in [
        pinFields('  \n '),
        pinFields('Route', source: missingFact(foreign)),
        pinFields('Route', source: foreign),
      ]) {
        expectInvalidWrite(await member.attempt(pinFact, fields));
        expect(await member.effects(), before);
      }
      expect(await room.appList(member.who), isEmpty);
      // Distinguish invalid source rejection from a disabled tool.
      await member.apply(pinFact, pinFields('Route'));
      expect(await room.appList(member.who), hasLength(1));
    },
  );

  test(
    'even the author cannot turn a Questions message into a Fact or disclose its text',
    () async {
      final room = await FactRoom.create(fixture().api);
      final author = await FactSession.open(room, asUser: room.author);
      const secrets = ['Private orchard question', 'Private orchard answer'];
      final question = await author.question(secrets.first);
      final before = await author.effects();
      final refused = await author.attempt(
        pinFact,
        pinFields(secrets.last, source: question),
      );
      expectInvalidWrite(refused);
      absent(refused.body, secrets);
      expect(await author.effects(), before);
      final source = await author.message('Discussion answer');
      final result = await author.apply(
        pinFact,
        pinFields(secrets.last, source: source),
      );
      expect(
        (await author.appMessage(source))['linkedFactCardId'],
        result['fact_id'],
      );
    },
  );
});
