import '../posts/mcp_post_lifecycle_pg_fixture.dart' show publishedPost;
import '../posts/mcp_post_pg_fixture.dart' show peer;
import 'mcp_cooperation_fixture.dart';

// Give even denied calls a valid target and a change that would be observable.
typedef ControlEdit = ({
  JsonObject args,
  JsonObject different,
  Future<void> Function() later,
});

Future<ControlEdit> editFor(Controls c, String tool) async {
  switch (tool) {
    case availability:
      return (
        args: {'action': 'set_limited', 'is_limited': true},
        different: {'action': 'set_limited', 'is_limited': false},
        later: () async {
          await c.mutate('userAvailabilitySetLimited(isLimited: false)');
        },
      );
    case profile:
      return (
        args: {'discoverability': false},
        different: {'discoverability': true},
        later: () async {
          await c.mutate('emailDiscoverabilitySet(enabled: true)');
        },
      );
    case notifications:
      return (
        args: {'email_digest': 'weekly'},
        different: {'email_digest': 'daily'},
        later: () async {
          await c.appPreferences('emailDigest: "off"');
        },
      );
    case wall:
      await c.mutate('setNoisyWallEnabled(enabled: false)');
      return (
        args: {'enabled': true},
        different: {'enabled': false},
        later: () async {
          await c.mutate('setNoisyWallEnabled(enabled: false)');
        },
      );
    case promote:
      final family = await c.cascade();
      return (
        args: {'person_id': family.keep},
        different: {'person_id': family.release},
        later: () => c.appUnblock(family.keep),
      );
    case blockPerson:
      final id = await c.person('Neighbour');
      return (
        args: {'person_id': id, 'cascade': true},
        different: {'person_id': id, 'cascade': false},
        later: () => c.appUnblock(id),
      );
    case pin:
    case unpin:
      final member = await peer(c.data, 'Addressee');
      final first = await publishedPost(c.data, [member]);
      final second = await publishedPost(c.data, [member]);
      if (tool == unpin) {
        await c.seedPin(first, pinned: true);
        await c.seedPin(second, pinned: true);
      }
      return (
        args: {'post_id': first},
        different: {'post_id': second},
        later: () => c.seedPin(first, pinned: tool == unpin),
      );
    default:
      throw ArgumentError(tool);
  }
}

Future<JsonObject> controlState(Controls c) async => {
  ...await c.blockState(),
  for (final table in [
    'user_availability',
    'notification_preference',
    'user_trust_preference',
    'user_privacy_setting',
    'beacon_pinned',
    'account_credential',
  ])
    table: await c.viewer.rows(table),
  'profile': (await c.data.mcp.oauth.query(
    'SELECT display_name,description,handle FROM public."user" WHERE id=@id',
    {'id': c.owner},
  )).single.toList(),
};
