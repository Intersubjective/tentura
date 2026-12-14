@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const _tool = 'tentura_request_publish';
const _operation = 'publish-desk';
const _email = 'courier@example.com';

Future<void> main() => RequestPgFixture.register('request_publish', (fixture) {
  group('Publishing a Request', () {
    Future<void> expectPublished(String id) async {
      final row = await fixture().row(id);
      expect(row['published_at'], isNotNull);
      expect(row['status'], BeaconStatus.open.smallintValue);
    }

    test('clean text opens the author’s draft without confirmation', () async {
      final data = fixture();
      final id = await data.seed(published: false);
      expectApplied(await data.call(_tool, _operation, {'request_id': id}));
      await expectPublished(id);
    });

    for (final field in ['description', 'title']) {
      test(
        'a stored contact email in the $field keeps the draft private until confirmed',
        () async {
          final data = fixture();
          await importPhantomContact(data.privacy, data.owner, email: _email);
          final id = await data.seed(
            published: false,
            title: field == 'title' ? 'Contact $_email' : 'Move the desk',
            description: field == 'description'
                ? 'Write to $_email for directions.'
                : 'Help carry the desk.',
          );
          final before = await data.row(id);
          final arguments = {'request_id': id};
          final response = await data.call(_tool, _operation, arguments);
          final pending = expectPrivacyRefusal(response, storedContactReason, [
            _email,
          ]);
          expect(pending, _operation);
          expect(await data.row(id), before);
          expectApplied(
            await data.call(_tool, pending, arguments, confirm: true),
          );
          await expectPublished(id);
        },
      );
    }

    test(
      'a 41-character private note excerpt in the description blocks publication',
      () async {
        final data = fixture();
        final phantom = await importPhantomContact(
          data.privacy,
          data.owner,
          email: _email,
        );
        const note =
            'Remember that the courtyard is locked until the caretaker arrives.';
        await savePrivateNote(data.owner, PersonSubject.phantom(phantom), note);
        final fragment = note.substring(9, 9 + 41);
        final id = await data.seed(
          published: false,
          description: 'For the move: [$fragment].',
        );
        final response = await data.call(_tool, _operation, {'request_id': id});
        expectPrivacyRefusal(response, privateNoteReason, [note, fragment]);
        final row = await data.row(id);
        expect(row['status'], BeaconStatus.draft.smallintValue);
        expect(row['published_at'], isNull);
      },
    );

    test('another author’s draft cannot be published', () async {
      final data = fixture();
      final id = await data.seed(published: false, foreign: true);
      final before = await data.row(id);
      final response = await data.call(_tool, _operation, {'request_id': id});
      expect(requireResult(response)['isError'], isTrue, reason: response.body);
      expect(await data.row(id), before);
    });
  });
});
