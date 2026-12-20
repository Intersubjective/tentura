@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/pg_wait.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import 'mcp_request_draft_pg_fixture.dart';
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
  Session? tx,
}) async {
  final id = generateId('F');
  // Keep the copies in a fixed order even when seeded back to back.
  await (tx ?? data.mcp.oauth.writer).execute(
    Sql.named('''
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
'''),
    parameters: {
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

Future<void> _expectDraftChanged(
  RequestPgFixture data,
  String id,
  Future<void> Function(Session tx) edit, {
  String operation = _operation,
}) async {
  late Future<http.Response> pending;
  await data.mcp.oauth.writer.runTx((tx) async {
    // Ordinary reads see the committed draft. Only once publication tries
    // to lock it do we make the change, committing as we release the lock.
    await tx.execute(
      Sql.named('SELECT id FROM public.beacon WHERE id = @id FOR UPDATE'),
      parameters: {'id': id},
    );
    var finished = false;
    pending =
        data
            .call(_tool, operation, {'request_id': id})
            .whenComplete(() => finished = true)
          ..ignore();
    final wait = Stopwatch()..start();
    while (true) {
      if (finished) {
        fail('Publish returned while locked: ${(await pending).body}');
      }
      final blocked = await tx.execute('''
SELECT EXISTS (
  SELECT 1 FROM pg_stat_activity
  WHERE datname = current_database()
    AND pg_backend_pid() = ANY(pg_blocking_pids(pid))
)
''');
      if (blocked.single.single == true) break;
      if (wait.elapsed >= kStableStateWait) {
        fail('Publish did not reach the draft row lock');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await edit(tx);
  });

  final result = requireResult(await pending.timeout(kCompletionWait));
  final row = await data.row(id);
  expect(
    {
      'isError': result['isError'],
      'structuredContent': result['structuredContent'],
      'status': row['status'],
      'published_at': row['published_at'],
      'factsBrought': await _factAnnouncements(data, id),
    },
    {
      'isError': isTrue,
      'structuredContent': containsPair('code', 'draft_changed'),
      'status': BeaconStatus.draft.smallintValue,
      'published_at': isNull,
      'factsBrought': isEmpty,
    },
  );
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

    group('Publishing a draft prepared with timing and requirements', () {
      for (final (shape, timing) in [
        ('a start and end window', windowTiming),
        ('a deadline day', deadlineTiming),
      ]) {
        test(
          'a retried publication of a draft with $shape keeps one publication, '
          'its timing and requirements, and forwards it to no one',
          () async {
            final data = fixture();
            final id = await saveDraft(
              data,
              'prepare-timed-desk',
              fullDraft(timing: timing),
            );
            final arguments = {'request_id': id};
            final first = expectApplied(
              await data.call(_tool, 'publish-timed-desk', arguments),
            );
            expect(first['structuredContent'], containsPair('request_id', id));
            final published = await storedRequest(data, id);
            expect(published['status'], BeaconStatus.open.smallintValue);
            expect(published['published_at'], isNotNull);

            final retry = expectApplied(
              await data.call(_tool, 'publish-timed-desk', arguments),
            );
            expect(retry['structuredContent'], first['structuredContent']);
            final row = await storedRequest(data, id);
            expect(row['status'], BeaconStatus.open.smallintValue);
            expect(row['published_at'], published['published_at']);
            expectStoredTiming(row, timing);
            expectStoredRequirements(row, draftRequirements);

            Future<int> count(String sql) async =>
                (await data.mcp.oauth.query(sql, {'id': id})).single.single!
                    as int;
            expect(
              await count(
                'SELECT count(*)::int FROM public.beacon_activity_event '
                'WHERE beacon_id = @id AND type = '
                '${BeaconActivityEventTypeBits.beaconPublished}',
              ),
              1,
            );
            expect(
              await count(
                'SELECT count(*)::int FROM public.beacon_forward_edge '
                'WHERE beacon_id = @id',
              ),
              0,
            );
          },
        );
      }
    });

    group('Retrying a Request publication', () {
      for (final (field, editedText) in [
        ('title', 'Move the community desk on Saturday'),
        ('description', 'Bring the desk to the library side entrance.'),
      ]) {
        test('returns the original result after a $field edit', () async {
          final data = fixture();
          final id = await data.seed(published: false);
          final arguments = {'request_id': id};
          final first = expectApplied(
            await data.call(_tool, _operation, arguments),
          );
          expect(first['structuredContent'], containsPair('request_id', id));
          final published = await data.row(id);
          expect(published['published_at'], isNotNull);
          expect(published['status'], BeaconStatus.open.smallintValue);

          await data.mcp.oauth.query(
            'UPDATE public.beacon SET $field = @text WHERE id = @id',
            {'text': editedText, 'id': id},
          );

          final response = await data.call(_tool, _operation, arguments);
          expect(await data.row(id), {...published, field: editedText});
          final retry = expectApplied(response);
          expect(retry['structuredContent'], first['structuredContent']);
        });
      }

      test(
        'returns the original result without confirmation after a contact email is added',
        () async {
          final data = fixture();
          await importPhantomContact(data.privacy, data.owner, email: _email);
          final id = await data.seed(published: false);
          final arguments = {'request_id': id};
          final first = expectApplied(
            await data.call(_tool, _operation, arguments),
          );
          expect(first['structuredContent'], containsPair('request_id', id));
          await data.mcp.oauth.query(
            'UPDATE public.beacon SET description = @text WHERE id = @id',
            {'text': 'Write to $_email for directions.', 'id': id},
          );

          final retry = expectApplied(
            await data.call(_tool, _operation, arguments),
          );
          expect(retry['structuredContent'], first['structuredContent']);
        },
      );

      test('rejects a completed operation ID for a different draft', () async {
        final data = fixture();
        final firstId = await data.seed(published: false);
        final otherId = await data.seed(published: false);
        final first = expectApplied(
          await data.call(_tool, _operation, {'request_id': firstId}),
        );
        expect(first['structuredContent'], containsPair('request_id', firstId));
        await expectPublished(firstId);

        final result = requireResult(
          await data.call(_tool, _operation, {'request_id': otherId}),
        );
        expect(result['isError'], isTrue);
        expect(
          result['structuredContent'],
          containsPair('code', 'operation_id_reused'),
        );
        final other = await data.row(otherId);
        expect(other['status'], BeaconStatus.draft.smallintValue);
        expect(other['published_at'], isNull);
      });

      test('rejects pending confirmation after a title edit', () async {
        final data = fixture();
        await importPhantomContact(data.privacy, data.owner, email: _email);
        final id = await data.seed(
          published: false,
          description: 'Write to $_email for directions.',
        );
        final arguments = {'request_id': id};
        final pending = expectPrivacyRefusal(
          await data.call(_tool, _operation, arguments),
          storedContactReason,
          [_email],
        );
        expect(pending, _operation);
        const title = 'Move the community desk on Saturday';
        await data.mcp.oauth.query(
          'UPDATE public.beacon SET title = @title WHERE id = @id',
          {'title': title, 'id': id},
        );

        final result = requireResult(
          await data.call(_tool, pending, arguments, confirm: true),
        );
        expect(result['isError'], isTrue);
        expect(
          result['structuredContent'],
          containsPair('code', 'operation_id_reused'),
        );
        final row = await data.row(id);
        expect(row['title'], title);
        expect(row['status'], BeaconStatus.draft.smallintValue);
        expect(row['published_at'], isNull);
      });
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
      group('Changes after the privacy scan', () {
        test(
          'a newly copied private note excerpt stays unannounced and requires confirmation on retry',
          () async {
            final data = fixture();
            final fragment = await _savePrivateNoteExcerpt(data);
            final id = await data.seed(published: false);
            await _expectDraftChanged(data, id, (tx) async {
              await _seedCopiedFact(data, id, 'Access: [$fragment].', tx: tx);
            });

            expectPrivacyRefusal(
              await data.call(_tool, 'publish-desk-retry', {'request_id': id}),
              privateNoteReason,
              [_privateNote, fragment],
            );
            final row = await data.row(id);
            expect(row['status'], BeaconStatus.draft.smallintValue);
            expect(row['published_at'], isNull);
            expect(await _factAnnouncements(data, id), isEmpty);
          },
        );

        test('even a clean first copy prevents publication', () async {
          final data = fixture();
          final id = await data.seed(published: false);
          await _expectDraftChanged(data, id, (tx) async {
            await _seedCopiedFact(data, id, 'Bring a trolley.', tx: tx);
          });
        });

        test(
          'edits to the title and then to an existing copied fact each prevent publication',
          () async {
            final data = fixture();
            final fragment = await _savePrivateNoteExcerpt(data);
            final id = await data.seed(published: false);
            final fact = await _seedCopiedFact(data, id, 'Bring a trolley.');
            const title = 'Move the community desk on Saturday';
            await _expectDraftChanged(data, id, (tx) async {
              await tx.execute(
                Sql.named(
                  'UPDATE public.beacon SET title = @title WHERE id = @id',
                ),
                parameters: {'title': title, 'id': id},
              );
            });
            expect((await data.row(id))['title'], title);

            await _expectDraftChanged(data, id, (tx) async {
              final update = await tx.execute(
                Sql.named(
                  'UPDATE public.beacon_fact_card SET fact_text = @text WHERE id = @id',
                ),
                parameters: {'text': 'Access: [$fragment].', 'id': fact},
              );
              expect(update.affectedRows, 1);
            }, operation: 'publish-edited-desk');
          },
        );
      });

      test(
        'replaying a publication after a fact is copied returns the original result without an announcement',
        () async {
          final data = fixture();
          final id = await data.seed(published: false);
          final arguments = {'request_id': id};
          final first = expectApplied(
            await data.call(_tool, _operation, arguments),
          );
          expect(first['structuredContent'], containsPair('request_id', id));
          await expectPublished(id);
          expect(await _factAnnouncements(data, id), isEmpty);
          await _seedCopiedFact(data, id, 'Bring a trolley.');

          final response = await data.call(_tool, _operation, arguments);
          expect(await _factAnnouncements(data, id), isEmpty);
          final retry = expectApplied(response);
          expect(retry['structuredContent'], first['structuredContent']);
        },
      );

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
}, grouped: true);
