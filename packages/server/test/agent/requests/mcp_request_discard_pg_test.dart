@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'mcp_request_draft_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

Future<void> main() => RequestPgFixture.register('request_discard', (fixture) {
  group('Discarding a Request draft', () {
    setUp(() async {
      final data = fixture();
      await data.mcp.oauth.query(
        'DELETE FROM public.beacon WHERE user_id = @owner',
        {'owner': data.owner},
      );
    });

    test(
      'the author’s draft is deleted and disappears from their reads and search',
      () async {
        final data = fixture();
        final id = await saveDraft(data, 'prepare-discard', {
          'title': 'Move the donated books',
          ...draftRequirements,
        });
        final kept = await data.seed(published: false);
        final reader = await readToken(data, data.owner);
        expect(
          await searchIds(data, reader, {'status': 'draft'}),
          unorderedEquals([id, kept]),
        );

        final first = expectApplied(
          await data.call(requestDiscardTool, 'discard-books', {
            'request_id': id,
          }),
        );
        expect(await requestRowExists(data, id), isFalse);
        await expectReadLikeMissing(data, reader, id);
        expect(await searchIds(data, reader, {'status': 'draft'}), [kept]);
        // Only the named draft goes.
        expect(
          (await storedRequest(data, kept))['status'],
          BeaconStatus.draft.smallintValue,
        );

        // A retry of the same operation returns the original result.
        final retry = expectApplied(
          await data.call(requestDiscardTool, 'discard-books', {
            'request_id': id,
          }),
        );
        expect(retry['structuredContent'], first['structuredContent']);
        expect(await ownRequestIds(data), [kept]);
      },
    );

    test('the author’s published Request is not discarded', () async {
      final data = fixture();
      final published = await data.seed(published: true);
      final before = await storedRequest(data, published);
      refusalOf(
        await data.call(requestDiscardTool, 'discard-published', {
          'request_id': published,
        }),
      );
      final after = await storedRequest(data, published);
      expect(after, before);
      expect(after['status'], BeaconStatus.open.smallintValue);
    });

    test('another author’s draft is not discarded', () async {
      final data = fixture();
      final foreign = await data.seed(published: false, foreign: true);
      final before = await storedRequest(data, foreign);
      refusalOf(
        await data.call(requestDiscardTool, 'discard-foreign', {
          'request_id': foreign,
        }),
      );
      expect(await storedRequest(data, foreign), before);
    });
  });
}, grouped: true);
