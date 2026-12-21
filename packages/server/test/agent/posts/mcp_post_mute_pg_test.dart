@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_post_lifecycle_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';

// A member mutes and unmutes a Post over MCP through the same preference path
// as the app's BeaconMuteSet and BeaconMuteClear. Muting changes nobody's
// access to the Post Chat.
Future<void> main() => registerPostTests('post_mute', (fixture) {
  late RequestPgFixture data;
  late String addressee;
  late String id;
  late String control;
  late ConfirmationGrant addresseeGrant;

  setUp(() async {
    data = fixture();
    addressee = await peer(data, 'Addressee');
    id = await publishedPost(data, [addressee]);
    // The app writes its mute on a twin Post, so the rows can be compared.
    control = await publishedPost(data, [addressee]);
    addresseeGrant = await writeGrant(data, addressee);
  });

  /// The stored mute without the Post ID, which differs between the twins.
  Future<JsonObjectOrNull> stored(String post, String user) async {
    final row = await muteRow(data, post, user);
    return row == null ? null : ({...row}..remove('beacon_id'));
  }

  final until = DateTime.utc(2031, 5, 4, 3, 2, 1);

  for (final (label, mutedUntil) in [
    ('for good', null as DateTime?),
    ('until a set time', until),
  ]) {
    for (final asAuthor in [false, true]) {
      final who = asAuthor ? 'the author' : 'an addressee';
      test(
        '$who mutes $label and unmutes as the app stores it',
        () async {
          final user = asAuthor ? data.owner : addressee;
          final grant = asAuthor ? data.grant : addresseeGrant;
          await appMuteSet(data, user, control, until: mutedUntil);
          expectApplied(
            await lifecycle(
              data,
              muteTool,
              id,
              as: grant,
              extra: {'muted_until': ?mutedUntil?.toIso8601String()},
            ),
          );
          final muted = await stored(id, user);
          expect(muted, isNotNull);
          expect(muted, await stored(control, user));
          if (mutedUntil != null) expect(muted!['muted_until'], mutedUntil);

          await appMuteClear(data, user, control);
          expectApplied(await lifecycle(data, unmuteTool, id, as: grant));
          expect(await stored(id, user), isNull);
          expect(await stored(control, user), isNull);
        },
      );
    }
  }

  test('muting and unmuting leave everyone’s Chat access as it was', () async {
    final stranger = await peer(data, 'Stranger');
    Future<List<Object?>> access() async => [
      for (final user in [data.owner, addressee, stranger])
        await mcpChat(data, user, id),
    ];
    final before = await access();
    expect(before[1], contains('ids'), reason: 'The addressee reads the Chat');

    expectApplied(await lifecycle(data, muteTool, id, as: addresseeGrant));
    expect(await muteRow(data, id, addressee), isNotNull);
    expect(await access(), before);
    for (final user in [data.owner, addressee, stranger]) {
      await expectChatMatchesApp(data, user, id);
    }

    expectApplied(await lifecycle(data, unmuteTool, id, as: addresseeGrant));
    expect(await muteRow(data, id, addressee), isNull);
    expect(await access(), before);
  });

  test(
    'a user who was never addressed is refused like an unknown Post',
    () async {
      final stranger = await peer(data, 'Stranger');
      final grant = await writeGrant(data, stranger);
      for (final tool in [muteTool, unmuteTool]) {
        expect(
          refusal(await lifecycle(data, tool, id, as: grant)),
          await unknownRefusal(data, tool, as: grant),
          reason: tool,
        );
        expect(await muteRow(data, id, stranger), isNull, reason: tool);
      }
    },
  );
});

typedef JsonObjectOrNull = Map<String, Object?>?;
