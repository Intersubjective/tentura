import 'package:test/test.dart';

import '../../../tool/lock_gate/path_table.dart';

void main() {
  test(
    'agent operation resources are registered after domain resources in lock paths',
    () {
      String kindName(ResourceKind kind) =>
          kind.wireName.replaceAll(RegExp('[_ ]'), '').toLowerCase();
      const requiredKinds = {'agentoperation', 'agentoperationeffect'};
      final agentKinds = ResourceKind.values
          .where((kind) => requiredKinds.contains(kindName(kind)))
          .toSet();
      expect(
        agentKinds.map(kindName),
        unorderedEquals(requiredKinds),
        reason: 'Register the operation and effect rows in the lock gate',
      );

      final domainKinds = {
        ResourceKind.owner,
        ResourceKind.pair,
        ResourceKind.request,
        ResourceKind.post,
        ResourceKind.invitation,
        ResourceKind.phantom,
        ResourceKind.job,
        ResourceKind.user,
        ResourceKind.anchorCursor,
      };
      for (final agent in agentKinds) {
        for (final domain in domainKinds) {
          expect(
            agent.index,
            greaterThan(domain.index),
            reason: '${agent.wireName} follows ${domain.wireName}',
          );
        }
      }

      for (final MapEntry(key: path, value: locks) in pathTable.entries) {
        final kinds = [for (final (kind, _, _) in locks) kind];
        final firstAgentLock = kinds.indexWhere(agentKinds.contains);
        if (firstAgentLock == -1) continue;
        expect(
          kinds.skip(firstAgentLock),
          everyElement(isIn(agentKinds)),
          reason: '$path must take all domain locks before agent locks',
        );
      }
    },
  );
}
