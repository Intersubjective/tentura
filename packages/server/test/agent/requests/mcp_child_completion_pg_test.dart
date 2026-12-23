@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';

import 'mcp_child_fixture.dart';

Future<void> main() => lifecycleTests('child_completion', (fixture) {
  test(
    'confirmed completion moves only the child to finished and the open parent accepts another child',
    () async {
      final f = fixture();
      final parent = await f.seed();
      final author = f.author;
      Future<List<String>> children(String group) async => jsonRows(
        (await author.hierarchy(descendantsTool, parent, {
          'group': group,
        }))['items'],
      ).map(hierarchyId).toList();
      final first = await author.draftUnder(parent);
      await author.publishChild(first);
      expect(await children('active'), [first]);
      await f.data.admitCommitters(first, count: 1);
      await f.data.privacy.setMode(f.data.grant, AgentConfirmMode.allOutward);
      expectReportedStatus(
        await f.data.confirmClose(first),
        BeaconStatus.closed,
      );
      expect((await f.app(first)).status, BeaconStatus.closed);
      expect((await f.app(parent)).status, BeaconStatus.open);
      expect(await children('active'), isEmpty);
      expect(await children('finished'), [first]);
      expect(
        await author.hierarchy(capabilitiesTool, parent),
        containsPair('canCreateChild', true),
      );
      await f.data.privacy.setMode(f.data.grant, AgentConfirmMode.negativeOnly);
      final second = await author.draftUnder(
        parent,
        operation: 'second-delivery',
      );
      expect(second, isNot(first));
      await author.publishChild(second);
      expect(await children('active'), [second]);
      expect(await children('finished'), [first]);
      expect((await f.app(parent)).status, BeaconStatus.open);
    },
  );
});
