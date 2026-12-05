@Tags(['add-person-lifecycle'])
@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/use_case/phantom_creation_case.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/fake_people_tags_repository.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

// Check the public call contract at runtime so an anchor requirement fails
// as an assertion and does not prevent the test library from compiling.
typedef _SaveWithoutPosition =
    Future<Object?> Function({
      required String name,
      required ConstellationAnchorPosition? position,
      required Set<String> tagIds,
      required String? note,
    });

void main() {
  test('A person can be added without assigning a map position', () async {
    const id = 'PH0123456789ab';
    const name = 'Anna';
    final sent = <WireSent>[];
    final realtime = buildTestRealtimeSync();
    final tags = PeopleTagsCase(
      FakePeopleTagsRepository(),
      realtime.case_,
      env: const Env(),
      logger: Logger.detached('PhantomCreationPosition'),
    );
    addTearDown(() async {
      await tags.dispose();
      await realtime.port.dispose();
    });

    await withRemoteWire(
      {
        'PhantomCreate': {'phantomCreate': id},
      },
      sent,
      (remote) async {
        final creation = PhantomCreationCase(
          PhantomRepository(remote),
          tags,
          (_, _) async => fail('No photo was specified'),
          (_, _) async => fail('No note was specified'),
        );

        final Object save = creation.save;
        expect(
          save,
          isA<_SaveWithoutPosition>(),
          reason: 'Adding someone without a chosen map point must accept null.',
        );
        await (save as _SaveWithoutPosition)(
          name: name,
          position: null,
          tagIds: const {},
          note: null,
        );
        final create = sent.single;
        expect(create.operationName, 'PhantomCreate');
        expect(create.variables['name'], name);
        expect(create.variables['position'], isNull);
      },
    );
  });
}
