@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const _tool = 'tentura_request_publish';
const _operation = 'publish-desk';
const _email = 'courier@example.com';

const _privateNote =
    'Reminder: the spare key is under the third flowerpot by the side gate.';

Future<String> _savePrivateNoteExcerpt(RequestPgFixture data) async {
  final phantom = await importPhantomContact(
    data.privacy,
    data.owner,
    email: _email,
  );
  await savePrivateNote(
    data.owner,
    PersonSubject.phantom(phantom),
    _privateNote,
  );
  return _privateNote.substring(10, 10 + 41);
}

Future<String> _seedCopiedFact(
  RequestPgFixture data,
  String requestId,
  String text, {
  int position = 0,
}) async {
  final id = generateId('F');
  // Keep the copies in a fixed order even when seeded back to back.
  await data.mcp.oauth.query(
    '''
WITH copied AS (
  INSERT INTO public.beacon_fact_card
    (id, beacon_id, fact_text, visibility, pinned_by, status, revision_seq,
     origin_fact_card_id, origin_revision_seq, origin_beacon_kind, created_at)
  VALUES (@id, @request, @text, ${BeaconFactCardVisibilityBits.public}, @owner,
          ${BeaconFactCardStatusBits.active}, 1, @origin, 1, 0, @created)
  RETURNING id, fact_text, pinned_by, created_at
)
INSERT INTO public.beacon_fact_card_revision
  (fact_card_id, seq, fact_text, actor_id, kind, attachments_json, created_at)
SELECT id, 1, fact_text, pinned_by, ${BeaconFactCardRevisionKindBits.copied},
       '[]'::jsonb, created_at
FROM copied
''',
    {
      'id': id,
      'request': requestId,
      'text': text,
      'owner': data.owner,
      'origin': generateId('F'),
      'created': DateTime.utc(2026, 1, 1, 0, 0, position),
    },
  );
  return id;
}

Future<List<Object?>> _factAnnouncements(
  RequestPgFixture data,
  String requestId,
) async {
  final rows = await data.mcp.oauth.query(
    '''
SELECT system_payload::text FROM public.beacon_room_message
WHERE beacon_id = @request
  AND semantic_marker = ${BeaconRoomSemanticMarker.factsBrought}
''',
    {'request': requestId},
  );
  return [for (final row in rows) jsonDecode(row.single! as String)];
}

Future<void> _expectFactAnnouncement(
  RequestPgFixture data,
  String requestId,
  String factId,
) async {
  final announcements = await _factAnnouncements(data, requestId);
  expect(announcements, hasLength(1));
  expect(announcements.single, containsPair('factCardIds', [factId]));
}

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

    group('Drafts with copied facts', () {
      test(
        'a private note excerpt keeps the draft and room private until confirmed',
        () async {
          final data = fixture();
          final fragment = await _savePrivateNoteExcerpt(data);
          final id = await data.seed(published: false);
          final factId = await _seedCopiedFact(
            data,
            id,
            'Access: [$fragment].',
          );
          final before = await data.row(id);
          expect(before['status'], BeaconStatus.draft.smallintValue);
          expect(before['published_at'], isNull);
          final arguments = {'request_id': id};

          final pending = expectPrivacyRefusal(
            await data.call(_tool, _operation, arguments),
            privateNoteReason,
            [_privateNote, fragment],
          );
          expect(await data.row(id), before);
          expect(await _factAnnouncements(data, id), isEmpty);

          expectApplied(
            await data.call(_tool, pending, arguments, confirm: true),
          );
          await expectPublished(id);
          await _expectFactAnnouncement(data, id, factId);
        },
      );

      test(
        'a stored contact email keeps the draft private until confirmed',
        () async {
          final data = fixture();
          await importPhantomContact(data.privacy, data.owner, email: _email);
          final id = await data.seed(published: false);
          await _seedCopiedFact(data, id, 'Write to $_email for directions.');
          final before = await data.row(id);
          final arguments = {'request_id': id};

          final pending = expectPrivacyRefusal(
            await data.call(_tool, _operation, arguments),
            storedContactReason,
            [_email],
          );
          expect(await data.row(id), before);

          expectApplied(
            await data.call(_tool, pending, arguments, confirm: true),
          );
          await expectPublished(id);
        },
      );

      test(
        'a private note excerpt in the second copied fact blocks publishing',
        () async {
          final data = fixture();
          final fragment = await _savePrivateNoteExcerpt(data);
          final id = await data.seed(published: false);
          await _seedCopiedFact(data, id, 'Bring a trolley.');
          await _seedCopiedFact(data, id, 'Access: [$fragment].', position: 1);

          expectPrivacyRefusal(
            await data.call(_tool, _operation, {'request_id': id}),
            privateNoteReason,
            [_privateNote, fragment],
          );
          final row = await data.row(id);
          expect(row['status'], BeaconStatus.draft.smallintValue);
          expect(row['published_at'], isNull);
        },
      );

      test('a clean copied fact is announced without confirmation', () async {
        final data = fixture();
        final id = await data.seed(published: false);
        final factId = await _seedCopiedFact(data, id, 'Bring a trolley.');

        expectApplied(await data.call(_tool, _operation, {'request_id': id}));

        await expectPublished(id);
        await _expectFactAnnouncement(data, id, factId);
      });
    });
  });
});
