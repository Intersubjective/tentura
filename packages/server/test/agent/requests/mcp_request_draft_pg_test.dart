@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const _tool = 'tentura_request_draft';
const _fields = {
  'title': 'Move the donated books',
  'description': 'Help take the boxes to the library and unload them.',
  'needs': ['transport', 'physical_help'],
  'primary_need': 'physical_help',
};

Future<void> main() => RequestPgFixture.register('request_draft', (fixture) {
  group('Preparing a private Request', () {
    setUp(() async {
      final data = fixture();
      await data.mcp.oauth.query(
        'DELETE FROM public.beacon WHERE user_id = @owner',
        {'owner': data.owner},
      );
    });

    Future<List<String>> ownIds() async {
      final data = fixture();
      final rows = await data.mcp.oauth.query(
        'SELECT id FROM public.beacon WHERE user_id = @owner',
        {'owner': data.owner},
      );
      return [for (final row in rows) row.single! as String];
    }

    Future<String> create(ConfirmationGrant grant) async {
      final result = expectApplied(
        await fixture().call(_tool, 'prepare-books', _fields, asGrant: grant),
      );
      final output = requireJsonMap(result['structuredContent']);
      expect(output['request_id'], isNotEmpty);
      return output['request_id']! as String;
    }

    test(
      'returns the saved draft with the author, text and chosen primary need',
      () async {
        final data = fixture();
        final id = await create(data.grant);
        expect(await ownIds(), [id]);
        final row = await data.row(id);
        expect(row['user_id'], data.owner);
        expect(row['kind'], 0);
        expect(row['status'], BeaconStatus.draft.smallintValue);
        expect(row['published_at'], isNull);
        expect(row['title'], _fields['title']);
        expect(row['description'], _fields['description']);
        expect(
          (row['needs']! as String).split(','),
          unorderedEquals(_fields['needs']! as List<String>),
        );
        expect(row['primary_need_slug'], _fields['primary_need']);
      },
    );

    test('retries reuse one draft per grant, not one per author', () async {
      final data = fixture();
      final second = await data.privacy.issue(
        scopes: requestScopes,
        state: 'another-consent',
      );
      expect(second.id, isNot(data.grant.id));
      expect(await grantOwner(data.privacy, second), data.owner);

      final firstId = await create(data.grant);
      expect(await create(data.grant), firstId);
      expect(await ownIds(), [firstId]);
      final secondId = await create(second);
      expect(secondId, isNot(firstId));
      expect(await ownIds(), unorderedEquals([firstId, secondId]));
      for (final id in [firstId, secondId]) {
        final row = await data.row(id);
        expect(row['status'], BeaconStatus.draft.smallintValue);
        expect(row['published_at'], isNull);
      }
    });

    test('editing by request ID replaces the draft text in place', () async {
      final data = fixture();
      final id = await data.seed(published: false);
      final before = await ownIds();
      expectApplied(
        await data.call(_tool, 'edit-draft', {
          'request_id': id,
          'title': _fields['title'],
          'description': _fields['description'],
        }),
      );
      expect(await ownIds(), before);
      final row = await data.row(id);
      expect(row['title'], _fields['title']);
      expect(row['description'], _fields['description']);
      expect(row['status'], BeaconStatus.draft.smallintValue);
      expect(row['published_at'], isNull);
    });
  });
});
