import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/inbox/domain/use_case/posts_case.dart';

import '../../support/test_realtime_sync.dart';

void main() {
  test(
    'a realtime Post participant update requests one Posts refresh',
    () async {
      final sync = buildTestRealtimeSync();
      final posts = PostsCase(_UnusedPostsRepository(), sync.case_);
      final refreshes = posts.changes.toList();

      sync.port.emitChange(
        const RealtimeEntityChange(
          kind: RealtimeEntityKind.participant,
          aggregateId: 'BsharedPost01',
          operation: RealtimeOperation.update,
          source: RealtimeChangeSource.serverInvalidation,
        ),
      );
      await sync.port.dispose();

      expect(await refreshes, hasLength(1));
    },
  );
}

final class _UnusedPostsRepository extends Fake
    implements PostsRepositoryPort {}
