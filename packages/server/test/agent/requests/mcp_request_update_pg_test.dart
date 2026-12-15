@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const _tool = 'tentura_request_update';
const _edits = {
  'title': 'Move two desks',
  'description': 'Please bring a van to the library.',
};
const _email = 'driver@example.com';

Future<void> main() => RequestPgFixture.register('request_update', (fixture) {
  group('Editing a published Request', () {
    test('the author can replace both title and description', () async {
      final data = fixture();
      final id = await data.seed(published: true);
      expectApplied(
        await data.call(_tool, 'edit-text', {
          'request_id': id,
          ..._edits,
        }),
      );
      final row = await data.row(id);
      expect(row['title'], _edits['title']);
      expect(row['description'], _edits['description']);
      expect(row['published_at'], isNotNull);
    });

    test('the author can mark enough help and return to open', () async {
      final data = fixture();
      final id = await data.seed(published: true);
      for (final (status, expected) in [
        ('enough_help', BeaconStatus.enoughHelp),
        ('open', BeaconStatus.open),
      ]) {
        expectApplied(
          await data.call(_tool, 'set-$status', {
            'request_id': id,
            'status': status,
          }),
        );
        final row = await data.row(id);
        expect(row['status'], expected.smallintValue);
        expect(row['published_at'], isNotNull);
      }
    });

    for (final field in ['title', 'description']) {
      test(
        'a stored contact email in the new $field blocks the entire edit',
        () async {
          final data = fixture();
          await importPhantomContact(data.privacy, data.owner, email: _email);
          final id = await data.seed(published: true);
          final before = await data.row(id);
          final response = await data.call(_tool, 'edit-contact', {
            'request_id': id,
            ..._edits,
            field: 'Ask $_email about the van',
          });
          expectPrivacyRefusal(response, storedContactReason, [_email]);
          expect(await data.row(id), before);
        },
      );
    }

    test('another author’s published text cannot be changed', () async {
      final data = fixture();
      final id = await data.seed(published: true, foreign: true);
      final before = await data.row(id);
      final response = await data.call(_tool, 'edit-text', {
        'request_id': id,
        ..._edits,
      });
      expect(requireResult(response)['isError'], isTrue, reason: response.body);
      expect(await data.row(id), before);
    });
  });
});
