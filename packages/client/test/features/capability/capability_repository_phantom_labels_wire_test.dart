import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/capability/data/repository/capability_repository.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

const _phantomId = 'PH0123456789ab';

void main() {
  test('reading a phantom returns every server slug in server order', () async {
    const slugs = ['storage', 'new_catalog_slug', 'transport'];
    final sent = <WireSent>[];
    await withRemoteWire(
      {
        'PhantomCapabilityLabels': {'phantomCapabilityLabels': slugs},
      },
      sent,
      (remote) async {
        final sync = TestRealtimeSyncPort();
        final repository = CapabilityRepository(remote, sync);
        try {
          final labels = await repository
              .fetchPhantomCapabilityLabels(_phantomId)
              .timeout(const Duration(seconds: 2));
          expect(sent, hasLength(1));
          expect(sent.single.operationName, 'PhantomCapabilityLabels');
          expect(sent.single.variables, {'phantomId': _phantomId});
          expect(labels, orderedEquals(slugs));
        } finally {
          await repository.dispose();
          await sync.dispose();
        }
      },
    );
  });

  test(
    'saving sends the complete replacement list for the specified phantom',
    () async {
      const slugs = ['storage', 'transport'];
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'PhantomCapabilityLabelsSet': {'phantomCapabilityLabelsSet': true},
        },
        sent,
        (remote) async {
          final sync = TestRealtimeSyncPort();
          final repository = CapabilityRepository(remote, sync);
          try {
            await repository
                .setPhantomCapabilityLabels(phantomId: _phantomId, slugs: slugs)
                .timeout(const Duration(seconds: 2));
            expect(sent, hasLength(1));
            expect(sent.single.operationName, 'PhantomCapabilityLabelsSet');
            expect(sent.single.variables, {
              'phantomId': _phantomId,
              'slugs': slugs,
            });
          } finally {
            await repository.dispose();
            await sync.dispose();
          }
        },
      );
    },
  );
}
