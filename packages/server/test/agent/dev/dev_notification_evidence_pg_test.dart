@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/notification/notification_copy_renderer.dart';
import 'package:tentura_server/domain/notification/notification_identity.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_people_read_pg_fixture.dart' show jsonRows;
import 'dev_evidence_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

Future<void> main() => DevPuppetPgFixture.register('rendered_evidence', (
  fixture,
) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start(
      qaAuthToken: evidenceQaToken,
      contactMatchHmacKeys: evidenceContactKeys,
    );
  });

  test(
    'a real overdue Request yields localized copy without changing state or exposing credentials',
    () async {
      final db = fixture();
      final actor = await createEvidenceActor(router, 'deadline-author');
      await db.query(
        '''
INSERT INTO public.notification_preference (account_id, locale)
VALUES (@user, 'ru') ON CONFLICT (account_id) DO UPDATE SET locale = EXCLUDED.locale
''',
        {'user': actor.user},
      );
      final request = await advanceEvidenceDeadline(db, router, actor.user);
      const unsubscribeToken = 'fixture-unsubscribe-token-never-in-evidence';
      const unsubscribeUrl =
          'https://qa.tentura.local/unsubscribe?t=$unsubscribeToken';
      await db.query(
        '''
UPDATE public.notification_outbox
SET action_url = @url,
    presentation_payload = presentation_payload || jsonb_build_object('unsubscribeUrl', @url::text)
WHERE account_id = @user AND beacon_id = @request
''',
        {'url': unsubscribeUrl, 'user': actor.user, 'request': request},
      );
      writeEvidenceMagicLink(actor.email);
      final sinkBefore = actor.sink.readAsBytesSync();
      final before = await evidenceOutbox(db, actor.user);
      expect(before, hasLength(1));
      final row = before.single;
      expect(row[2], 'request_stale');
      final facts = requireJsonMap(jsonDecode(row[4]! as String));
      expect(facts, containsPair('staleReason', 'deadlinePassed'));
      final rendered = await _renderRow(actor.user, request, row, locale: 'ru');
      expect(rendered.sentence, contains('Срок прошёл'));

      final response = await router.call(devNotificationsRenderedTool, {
        'act_as': actor.user,
      });
      final output = devToolOutput(response);
      final items = jsonRows(output['items']);
      expect(items, hasLength(1));
      _expectRenderedItem(items.single, row, rendered);
      final result = jsonEncode(requireResult(response));
      for (final secret in [
        qaVerifyUrl,
        qaMagicCode,
        qaMagicToken,
        unsubscribeUrl,
        unsubscribeToken,
        evidenceQaToken,
        devMcpToken,
      ]) {
        expect(result, isNot(contains(secret)));
      }
      expect(
        await evidenceOutbox(db, actor.user),
        before,
        reason: 'Read, seen, and e-mailed timestamps must stay unchanged',
      );
      expect(actor.sink.readAsBytesSync(), sinkBefore);
    },
  );

  test('each puppet sees only its own notifications, newest first', () async {
    final db = fixture();
    final a = await createEvidenceActor(router, 'evidence-a');
    final b = await createEvidenceActor(router, 'evidence-b');
    writeEvidenceMagicLink(a.email);
    writeEvidenceMagicLink(b.email);
    final aOld = await advanceEvidenceDeadline(db, router, a.user);
    final bRequest = await advanceEvidenceDeadline(db, router, b.user);
    final aNew = await advanceEvidenceDeadline(db, router, a.user);
    await db.query(
      '''
UPDATE public.notification_outbox
SET created_at = now() - interval '1 day', read_at = now(), seen_at = now(), emailed_at = now()
WHERE beacon_id = @request
''',
      {'request': aOld},
    );
    final aRows = await evidenceOutbox(db, a.user);
    final bRows = await evidenceOutbox(db, b.user);
    expect(aRows, hasLength(2));
    expect(bRows, hasLength(1));
    for (final (actor, before, requests) in [
      (a, aRows, [aNew, aOld]),
      (b, bRows, [bRequest]),
    ]) {
      final output = devToolOutput(
        await router.call(devNotificationsRenderedTool, {'act_as': actor.user}),
      );
      final items = jsonRows(output['items']);
      expect(items, hasLength(before.length));
      for (final (index, item) in items.indexed) {
        final row = before[index];
        final copy = await _renderRow(
          actor.user,
          requests[index],
          row,
          locale: 'en',
        );
        _expectRenderedItem(item, row, copy);
      }
      expect(await evidenceOutbox(db, actor.user), before);
    }
  });

  for (final argument in ['user_id', 'email']) {
    test(
      'notification inspection rejects an extra $argument selector',
      () async {
        final a = await createEvidenceActor(router, 'notification-inspector');
        final b = await createEvidenceActor(router, 'notification-target');
        await advanceEvidenceDeadline(fixture(), router, b.user);
        expectEvidenceRejectsExtraArguments(
          await router.call(devNotificationsRenderedTool, {
            'act_as': a.user,
            argument: argument == 'email' ? b.email : b.user,
          }),
        );
      },
    );
  }
});

Future<NotificationCopy> _renderRow(
  String actor,
  String request,
  List<Object?> row, {
  required String locale,
}) async {
  final identities = await getIt<NotificationIdentityPort>().resolve(actor, [
    IdentityRequest(beaconId: request, actorId: row[5] as String?),
  ]);
  return const NotificationCopyRenderer().render(
    presentationKey: row[2]! as String,
    kind: NotificationKind.values.byName(row[1]! as String),
    facts: requireJsonMap(jsonDecode(row[4]! as String)),
    identity: identities.single,
    locale: locale,
    tzOffsetMinutes: 0,
    // The server renders relative to the current time, not to when the row was
    // created: they fall in different years on 1 January.
    now: DateTime.timestamp(),
  );
}

void _expectRenderedItem(
  Map<String, Object?> item,
  List<Object?> row,
  NotificationCopy copy,
) {
  expect(item, containsPair('id', row[0]));
  expect(item, containsPair('kind', row[1]));
  expect(item, containsPair('presentation_key', row[2]));
  expect(item['created_at'], isA<String>());
  expect(
    DateTime.tryParse(item['created_at']! as String)?.toUtc(),
    (row[3]! as DateTime).toUtc(),
  );
  expect(item, containsPair('title', copy.headline));
  expect(item, containsPair('body', copy.sentence));
}
