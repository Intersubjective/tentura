@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/post_publish_result.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/post_publish_pg_support.dart';

final _author = postPublishAuthor(0);
final _post = postPublishId('warm', 0);
const _draftBody = 'Text saved before sending';
const _accent = 'e\u0301';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_POST_BODY_GRAPHEME_TEST_DB',
    defaultNamePrefix: 'tentura_test_post_body_grapheme',
  );
  final unavailable = await pgSkipReason(target);
  if (unavailable != null) {
    test('Post publication requires reachable Postgres', () {
      fail(unavailable);
    });
    return;
  }

  late DisposablePgWriterSession session;
  late Connection writer;
  late TenturaDb db;
  late PostCase posts;

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    writer = session.writer;
    db = openDisposablePgDatabase(target);
    posts = PostPublishHarness.build(db, target.databaseEnv).posts;
  });

  tearDownAll(() async {
    await tearDownDisposablePgWriter(session: session, drift: db);
  });

  setUp(() async {
    await seedPostPublishFixture(writer);
    await posts.updatePostDraft(
      authorId: _author,
      beaconId: _post,
      body: _draftBody,
      forwardPolicy: BeaconForwardPolicyValue.closed,
      lifetimeHours: 24,
    );
  });

  Future<PostPublishResult> publish(String body) => posts.publish(
    authorId: _author,
    beaconId: _post,
    body: body,
    mentionUserIds: const [],
    mentionOffsets: const [],
    mentionLengths: const [],
    recipientIds: const [postPublishRecipient],
    notes: const {},
  );

  Future<ResultRow> publicationState() async => (await writer.execute(
    Sql.named('''
      SELECT status, post_root_message_id, description, forward_policy,
        post_lifetime_hours, published_at, expires_at,
        (SELECT count(*) FROM public.beacon_room_message m
         WHERE m.beacon_id = b.id) AS messages,
        (SELECT count(*) FROM public.beacon_forward_edge e
         WHERE e.beacon_id = b.id AND e.recipient_id = @recipient) AS forwards,
        (SELECT count(*) FROM public.inbox_item i
         WHERE i.beacon_id = b.id AND i.user_id = @recipient) AS inbox_items
      FROM public.beacon b WHERE b.id = @id
    '''),
    parameters: {'id': _post, 'recipient': postPublishRecipient},
  )).single;

  Future<void> leaveOpenWithoutRoot() async {
    // Fail root insertion after the status transaction commits, leaving the
    // same state that the next publish call would recover in production.
    await writer.execute(r'''
      CREATE FUNCTION public.refuse_test_root() RETURNS trigger
      LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION 'injected root insertion failure' USING ERRCODE = '23514';
      END
      $$
    ''');
    await writer.execute('''
      CREATE TRIGGER refuse_test_root AFTER INSERT ON public.beacon_room_message
      FOR EACH ROW EXECUTE FUNCTION public.refuse_test_root()
    ''');
    try {
      await expectLater(
        publish(_draftBody),
        throwsA(
          isA<ServerException>()
              .having((e) => e.code, 'SQLSTATE', '23514')
              .having(
                (e) => e.message,
                'error',
                'injected root insertion failure',
              ),
        ),
      );
    } finally {
      await writer.execute(
        'DROP TRIGGER refuse_test_root ON public.beacon_room_message',
      );
      await writer.execute('DROP FUNCTION public.refuse_test_root()');
    }
  }

  for (final (label, status) in [
    ('a saved draft', BeaconStatus.draft),
    ('an open Post awaiting its root', BeaconStatus.open),
  ]) {
    test(
      'refuses 2,049 graphemes in $label and delivers 2,048 exactly once',
      () async {
        if (status == BeaconStatus.open) await leaveOpenWithoutRoot();
        final before = await publicationState();
        expect(before.toList().take(5), [
          status.smallintValue,
          null,
          _draftBody,
          BeaconForwardPolicyValue.closed.value,
          24,
        ]);
        expect(before.toList().skip(7), [0, 0, 0]);

        // Also exercise a body that fits the room's older code-unit cap, so
        // the publication limit cannot be implemented by the room guard alone.
        final over = status == BeaconStatus.draft
            ? _accent * 2049
            : '${'x' * 2048}$_accent';
        await expectLater(
          publish(over),
          throwsA(
            isA<BeaconCreateException>().having(
              (e) => e.code.codeNumber,
              'code',
              const BeaconExceptionCodes(
                BeaconExceptionCode.beaconCreateException,
              ).codeNumber,
            ),
          ),
        );
        expect(
          (await publicationState()).toList(),
          before.toList(),
        );

        final body = _accent * 2048;
        final result = await publish(body);
        expect(result.beaconId, _post);
        expect((await publish(body)).rootMessageId, result.rootMessageId);
        final after = await publicationState();
        expect(after[0], BeaconStatus.open.smallintValue);
        expect(after[1], result.rootMessageId);
        expect(after.toList().skip(7), [1, 1, 1]);
        final root = (await writer.execute(
          Sql.named('''
          SELECT id, author_id, body, reply_to_message_id
          FROM public.beacon_room_message WHERE beacon_id = @id
        '''),
          parameters: {'id': _post},
        )).single;
        expect(root.toList(), [result.rootMessageId, _author, body, null]);
      },
    );
  }
}
