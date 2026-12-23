@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_child_fixture.dart';

Future<void> main() => lifecycleTests('child_denial', (fixture) {
  test(
    'no admission, hidden, foreign draft and unknown parents are indistinguishable and cause no writes',
    () async {
      final f = fixture();
      final readable = await f.seed();
      final reader = await f.reader(readable);
      final hidden = await f.seed();
      final draft = await f.seed(status: BeaconStatus.draft);
      expect(await reader.canSee(readable), isTrue);
      expect(await reader.canSee(hidden), isFalse);
      final fact = await pinFact(readable, f.author.id, 'Meet here');
      final before = await childEffects(f);
      await reader.expectUnavailableLikeUnknown(
        createChildTool,
        [hidden, draft, readable],
        factIds: [fact],
      );
      expect(await childEffects(f), before);
    },
  );

  for (final status in [
    BeaconStatus.closed,
    BeaconStatus.cancelled,
    BeaconStatus.draft,
  ]) {
    test(
      'an author cannot coordinate a new child under a ${status.name} Request',
      () async {
        final f = fixture();
        final parent = await f.seed(status: status);
        final before = await childEffects(f);
        expectMcpRefusal(
          await f.author.call(createChildTool, childInput(parent)),
          'parent_not_coordinatable',
        );
        expect(await childEffects(f), before);
      },
    );
  }
});
