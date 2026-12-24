import 'package:test/test.dart';

import '../../../tool/lock_gate/path_table.dart';

void main() {
  test(
    'Field arrangement locks owner, anchors, magnets and snapshots before the operation',
    () {
      final path = pathTable['field arrange apply'];
      expect(
        path,
        isNotNull,
        reason: 'Register the field arrange apply lock path',
      );
      final kinds = [for (final (kind, _, _) in path!) kind];
      expect(kinds.first, ResourceKind.owner);
      expect(kinds, contains(ResourceKind.agentOperation));
      final operation = kinds.indexOf(ResourceKind.agentOperation);
      expect(
        kinds.take(operation),
        isNot(contains(ResourceKind.agentOperationEffect)),
      );
      expect(
        kinds.skip(operation),
        everyElement(
          isIn([
            ResourceKind.agentOperation,
            ResourceKind.agentOperationEffect,
          ]),
        ),
      );
      // The gate already represents a magnet or a snapshot lock by its
      // owner scope. Reuse those steps, or accept a distinct row resource
      // identified by its target, without prescribing new enum wire names.
      Matcher step(String resource, LockStep existing) => anyOf(
        existing,
        predicate<LockStep>(
          (step) =>
              step.$2.toLowerCase().contains(resource) ||
              step.$1.name.toLowerCase().contains(resource),
        ),
      );
      expect(
        path.take(operation),
        containsAllInOrder([
          predicate<LockStep>((step) => step.$1 == ResourceKind.owner),
          step('anchor', pathTable['anchor batch']!.last),
          step('magnet', pathTable['tag magnet']!.single),
          step('snapshot', pathTable['layout snapshot save']!.single),
        ]),
      );
    },
  );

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
