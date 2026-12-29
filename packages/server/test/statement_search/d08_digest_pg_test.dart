@Tags(['pg', 'repo-files', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart' show Fake;
import 'package:postgres/postgres.dart' show Connection, QueryMode;
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/notification_identity_repository.dart';
import 'package:tentura_server/data/repository/notification_outbox_repository.dart';
import 'package:tentura_server/data/repository/notification_preference_repository.dart';
import 'package:tentura_server/data/repository/statement_review_delivery_repository.dart';
import 'package:tentura_server/data/repository/verified_contact_repository.dart';
import 'package:tentura_server/data/service/email/email_link_builder.dart';
import 'package:tentura_server/data/service/email/templates/email_template_renderer.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/email_notification_content.dart';
import 'package:tentura_server/domain/port/attention_ack_port.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/domain/use_case/statement_authoring_case.dart';
import 'package:tentura_server/domain/use_case/statement_review_case.dart';
import 'package:tentura_server/domain/use_case/unsubscribe_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../support/deny_direct_grants.dart';
import '../support/statement_consent_fixture.dart';

const _a = authorId;
const _b = subjectId;
const _c = viewerId;
const _d = secondViewerId;
const _to = 'reviews@example.com';
const _origin = 'https://app.example';
const _request = 'B5b0000000001';
const _title = 'Vermilion workshop';
const _note = 'Thank you for the cobalt tiles.';
const _words = 'Catalogued the obsidian collection.';
const _otherWords = 'Restored the azurite mosaic.';
const _fields = '''
accountId pushCategories emailCategories mutedInAppEventClasses
quietHoursStart quietHoursEnd tzOffsetMinutes emailDigest snoozeUntil
lockScreenSafe locale statementReviewDigest
''';
const _connection = 'New connection — You and Robin are now connected';

// The clock starts at the next day's 08:00 UTC. No sleep or real worker tick.
final _today = DateTime.timestamp();
DateTime _at(int day, [int hour = 8]) =>
    DateTime.utc(_today.year, _today.month, _today.day + 1 + day, hour);

final _env = Env(
  environment: Environment.test,
  emailDigestHour: 8,
  publicOrigin: _origin,
  unsubscribeSigningSecret: 'digest-test-secret',
  printEnv: false,
);

typedef _Delivery = ({
  String to,
  String locale,
  EmailDigestContent content,
  RenderedEmail rendered,
  String? unsubscribe,
});

/// Record *every* handoff, even one whose acknowledgement is lost. Assertions
/// are outside the sender because runDue catches transport exceptions.
final class _Transport extends Fake implements EmailSenderPort {
  final deliveries = <_Delivery>[];
  final immediate = <String>[];
  bool loseReply = false;

  @override
  Future<void> sendDigestEmail({
    required String to,
    required String locale,
    required EmailDigestContent content,
    String? listUnsubscribeUrl,
  }) async {
    deliveries.add((
      to: to,
      locale: locale,
      content: content,
      rendered: const EmailTemplateRenderer().renderDigest(
        content: content,
        locale: locale,
      ),
      unsubscribe: listUnsubscribeUrl,
    ));
    if (loseReply) throw StateError('Lost acknowledgement');
  }

  @override
  Future<void> sendNotificationEmail({
    required String to,
    required String locale,
    required EmailNotificationContent content,
    String? listUnsubscribeUrl,
  }) async => immediate.add(to);
}

final class _Digest {
  _Digest(this.f);
  final StatementConsentFixture f;
  final transport = _Transport();
  Connection get pg => f.pg;
  StatementAuthoringCase get author => getIt<StatementAuthoringCase>();

  Future<void> prepare() async {
    await f.trust(_a, _b);
    await f.trust(_c, _b);
    await pg.execute('''
UPDATE public."user" SET display_name = 'Robin' WHERE id = '$_d'
''');
    await verifyEmail();
  }

  Future<void> verifyEmail() async {
    await pg.execute('''
INSERT INTO public.account_verified_contact (id, account_id, kind, value, last_source)
VALUES ('${generateId('VC')}', '$_b', 'email', '$_to', 'email_otp')
''', queryMode: QueryMode.simple);
    expect(
      await VerifiedContactRepository(f.db).getPrimaryEmailForAccount(_b),
      _to,
    );
  }

  Future<Object?> graph(String actor, String operation, String document) async {
    final response = await f.handler(
      Request(
        'POST',
        Uri.parse('http://127.0.0.1:2080/api/v2/graphql'),
        headers: {
          'authorization': 'Bearer ${await f.signIn(actor)}',
          'content-type': 'application/json',
        },
        body: jsonEncode({'query': document}),
      ),
    );
    final raw = await response.readAsString();
    expect(response.statusCode, 200, reason: raw);
    final body = jsonDecode(raw) as Json;
    expect(body['errors'], anyOf(isNull, isEmpty), reason: raw);
    return (body['data']! as Json)[operation];
  }

  Future<Json> prefs({String actor = _b, String? patch}) async {
    final op = patch == null
        ? 'notificationPreferences'
        : 'notificationPreferencesUpdate';
    final result = await graph(
      actor,
      op,
      patch == null
          ? 'query { $op { $_fields } }'
          : 'mutation { $op($patch) { $_fields } }',
    );
    expect(result, isA<Json>());
    expect(result, containsPair('accountId', actor));
    return result! as Json;
  }

  Future<void> configure({
    bool enabled = true,
    String cadence = 'daily',
    String locale = 'en',
    String extra = '',
  }) async {
    final result = await prefs(
      patch:
          '''
statementReviewDigest: $enabled, emailDigest: "$cadence", locale: "$locale" $extra
''',
    );
    expect(result['statementReviewDigest'], enabled);
    expect(result['emailDigest'], cadence);
  }

  Future<StatementReceipt> submit({
    String from = _a,
    int day = 0,
    String subject = _b,
    String? request,
  }) => withClock(
    Clock.fixed(_at(day, 5)),
    () => author.submit(
      authorId: from,
      subjectId: subject,
      text: from == _a ? _words : _otherWords,
      submissionKey: 'work-$from-$subject',
      requestId: request,
    ),
  );

  Future<List<String>> cards(String kind, {int day = 0}) =>
      withClock(Clock.fixed(_at(day, 7)), () async {
        final feed = await getIt<AttentionQueryPort>().attentionFeed(
          accountId: _b,
          view: AttentionFeedView.all,
        );
        return [
          for (final item in feed.page.items)
            if (item.presentationKey == kind) item.id,
        ];
      });

  EmailDigestCase worker(TenturaDb db) => EmailDigestCase(
    NotificationPreferenceRepository(db),
    NotificationOutboxRepository(db),
    VerifiedContactRepository(db),
    transport,
    EmailLinkBuilder(_env),
    _env,
    Logger('digest-test'),
    identity: NotificationIdentityRepository(db),
  );

  // Each pass has a fresh case and repositories. The two workers have
  // independent Drift pools connected to the same disposable database.
  Future<void> run(int day, {int hour = 8, bool race = false}) async {
    final now = _at(day, hour);
    await withClock(
      Clock.fixed(now),
      () => Future.wait([
        worker(f.db).runDue(now: now),
        if (race) worker(getIt<TenturaDb>()).runDue(now: now),
      ]),
    );
    expect(transport.immediate, isEmpty);
    expect(f.channels.emails, isEmpty);
  }

  void quiet() => expect(transport.deliveries, isEmpty);

  /// Consume exactly one message for this pass. A review links to the Activity
  /// root, not to an item, even if the review is the only one in the mailbox.
  _Delivery take({
    bool ordinary = false,
    bool review = true,
    String locale = 'en',
  }) {
    expect(transport.deliveries, hasLength(1));
    final mail = transport.deliveries.removeLast();
    expect(mail.to, _to);
    expect(mail.locale, locale);
    expect(mail.content.totalItems, (ordinary ? 1 : 0) + (review ? 1 : 0));
    final entries = mail.content.sections.expand((s) => s.entries);
    final links = entries.where(
      (e) => const {
        '$_origin/#/home/inbox',
        '$_origin/#/home/activity',
      }.contains(e.url),
    );
    expect(links, hasLength(review ? 1 : 0));
    final body = mail.rendered;
    expect(body.subject.trim(), isNotEmpty);
    if (review) {
      final link = links.single;
      expect(link.lineCount, 1);
      expect(
        body.text
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line == link.url),
        hasLength(1),
      );
      expect('href="${link.url}"'.allMatches(body.html), hasLength(1));
      final label = switch (link) {
        EmailDigestLine(:final text) => text,
        EmailDigestGroup(:final lines) => lines.single,
      };
      expect(
        label.toLowerCase(),
        matches(
          locale == 'ru'
              ? 'утвержд|отзыв|провер|рассмотр|одобр|подтвер|описан|высказыван|сведени|упоминан|рекомендац|согласован|решени|заявлен'
              : 'statement|review|approval',
        ),
      );
      expect(body.text, contains(label));
      expect(
        body.html
            .replaceAll('&quot;', '"')
            .replaceAll('&#39;', "'")
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll('&amp;', '&'),
        contains(label),
      );
    }
    if (ordinary) {
      if (!review) {
        expect(body.text, contains('People\n- $_connection\n'));
        expect(body.html, contains('<h3>People</h3>'));
        expect(body.text, isNot(contains('/#/home/')));
        expect(body.html, isNot(contains('/#/home/')));
      }
      for (final part in [body.text, body.html]) {
        expect(part, contains(_connection));
        expect(part, contains('$_origin/#/profile/view/$_d'));
      }
    }
    return mail;
  }

  /// Same event and access policy as the production connection receipt.
  Future<void> ordinary(int day) => pg.execute('''
INSERT INTO public.notification_outbox (
 id, account_id, category, kind, priority, title, body, action_url,
 dedup_key, source_event_key, destination_kind, target_entity_id,
 presentation_key, presentation_payload, access_policy, actor_user_id, created_at
) VALUES (
 'connection-$day', '$_b', 'connections', 'inviteAccepted', 'normal',
 'STALE', 'STALE', '/#/profile/view/$_d', 'connection-$day', 'connection-$day',
 'profile', '$_d', 'mutual_connection_formed',
 '{"eventType":"mutualConnectionFormed","actorUserId":"$_d","actorName":"Robin","targetEntityId":"$_d"}',
 'profile', '$_d', '${_at(day, 6).toIso8601String()}'
)
''');

  Future<List<String>> emailed() async => [
    for (final row in await pg.execute('''
SELECT id FROM public.notification_outbox WHERE account_id = '$_b'
AND emailed_at IS NOT NULL ORDER BY id
'''))
      row.single! as String,
  ];

  /// Ordinary receipts use PostgreSQL now(), not the worker's injected clock.
  /// Move only an already-sent receipt onto the simulated timeline.
  Future<void> alignOrdinaryClock(int day) async {
    expect(
      await pg.execute('''
UPDATE public.notification_outbox SET emailed_at = '${_at(day).toIso8601String()}'
WHERE id = 'connection-$day' AND emailed_at IS NOT NULL RETURNING id
'''),
      hasLength(1),
    );
  }
}

Future<Set<String>> _tables(Connection pg) async => {
  for (final row in await pg.execute(
    "SELECT tablename FROM pg_tables WHERE schemaname = 'public'",
  ))
    row.single! as String,
};

void main() {
  test(
    'operators can find the default, weekly limit and review send hour at EMAIL_DIGEST_HOUR',
    () {
      final lines = File('../../.env.example').readAsLinesSync();
      final setting = RegExp(r'^\s*#?\s*EMAIL_DIGEST_HOUR\s*=');
      expect(lines, contains(matches(setting)));
      // A setting assignment is not guidance. Accept a comment block next to
      // the setting (even across blank lines), or one naming it elsewhere.
      final assignment = RegExp(r'^\s*#?\s*[A-Z][A-Z_0-9]+\s*=');
      final blocks = <String>[];
      final comments = <String>[];
      var followsHour = false;
      for (final line in [...lines, 'END=']) {
        if (assignment.hasMatch(line)) {
          final block = comments.join(' ').toLowerCase();
          if (followsHour ||
              setting.hasMatch(line) ||
              block.contains('email_digest_hour')) {
            blocks.add(block);
          }
          comments.clear();
          followsHour = setting.hasMatch(line);
        } else if (line.trimLeft().startsWith('#')) {
          comments.add(line.trimLeft().substring(1).trim());
        }
      }
      final guide = blocks
          .where((b) => b.contains('statement') && b.contains('review'))
          .join('. ')
          .replaceAll(RegExp(r'\s+'), ' ');
      // The ordinary digest already documents its local hour. Require the
      // review explanation itself to connect the two schedules.
      expect(
        guide.split(RegExp('[.!?]')),
        contains(
          allOf(
            matches('statement|review'),
            matches(
              r'email_digest_hour|\bhour\b|send time|schedule|sent at|same time',
            ),
          ),
        ),
        reason:
            'Explain that EMAIL_DIGEST_HOUR also controls statement reviews',
      );
      expect(
        guide,
        matches(
          '(?:off|disabled|false) by default|default(?:s to|:)?[ -](?:off|false|disabled)|default[- ]off|opt.in only',
        ),
      );
      expect(
        guide,
        matches(
          'at most weekly|(?:once|one|1)(?: [a-z]+){0,4} (?:week|7 days|seven days)|weekly (?:cap|limit)',
        ),
      );
    },
  );

  group('existing daily accounts', () {
    late _Digest h;
    late Set<String> oldTables;
    setUpAll(() async {
      final fixture = await StatementConsentFixture.provision(
        upgrade: (
          version: '0420', // Preference shape before review digests.
          seed: (Connection pg) async {
            oldTables = await _tables(pg);
            await pg.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$_a', '$authorName', 'pk-$_a'), ('$_b', 'Reader', 'pk-$_b'),
       ('$_c', 'Other', 'pk-$_c'), ('$_d', 'Robin', 'pk-$_d');
INSERT INTO public.notification_preference (account_id, email_digest, locale, quiet_hours_start, quiet_hours_end)
VALUES ('$_b', 'daily', 'ru', 1200, 360)
''', queryMode: QueryMode.simple);
          },
        ),
      );
      h = _Digest(fixture);
      await h.prepare();
    });

    test(
      'upgrading preserves the row without subscribing or exposing new storage',
      () async {
        await h.submit();
        await h.run(0);
        h.quiet();
        final prefs = await h.prefs();
        expect(prefs['locale'], 'ru');
        expect(prefs['quietHoursStart'], 1200);
        expect(prefs['emailDigest'], 'daily');
        expect(prefs['statementReviewDigest'], isFalse);
        final added = (await _tables(h.pg)).difference(oldTables);
        await expectNoDirectGrants(h.pg, ['notification_preference', ...added]);
      },
    );
  });

  group('outstanding statement reviews', () {
    late StatementConsentFixture f;
    late _Digest h;
    setUpAll(() async {
      f = await StatementConsentFixture.provision();
    });
    setUp(() async {
      await f.reset();
      h = _Digest(f);
      await h.prepare();
    });

    test(
      'missing preferences stay opted out; ordinary daily content, cadence and emailed rows are unchanged',
      () async {
        await h.submit();
        expect(
          await h.pg.execute(
            "SELECT 1 FROM notification_preference WHERE account_id = '$_b'",
          ),
          isEmpty,
        );
        await h.run(0);
        h.quiet();
        expect(await h.emailed(), isEmpty);
        await h.ordinary(1);
        await h.run(1);
        final first = h.take(ordinary: true, review: false);
        expect(first.rendered.subject, 'Your Tentura summary');
        expect(await h.emailed(), ['connection-1']);
        await h.alignOrdinaryClock(1);
        await h.ordinary(2);
        await h.run(1);
        h.quiet();
        expect(await h.emailed(), ['connection-1']);
        await h.run(2);
        expect(h.take(ordinary: true, review: false).rendered, first.rendered);
        expect(await h.emailed(), ['connection-1', 'connection-2']);
        final defaults = await h.prefs();
        expect(defaults['emailDigest'], 'daily');
        expect(defaults['statementReviewDigest'], isFalse);
      },
    );

    test(
      'authenticated V2 changes just the opt-in and a locale-only update preserves it',
      () async {
        final other = await h.prefs(actor: _a);
        expect(other['statementReviewDigest'], isFalse);
        final before = await h.prefs(
          patch: '''
emailDigest: "weekly", emailCategories: ["connections"], pushCategories: ["ambient"],
quietHoursStart: 1200, quietHoursEnd: 360, tzOffsetMinutes: -240, lockScreenSafe: true
''',
        );
        expect(before['statementReviewDigest'], isFalse);
        final opted = {...before, 'statementReviewDigest': true};
        expect(await h.prefs(patch: 'statementReviewDigest: true'), opted);
        expect(await h.prefs(), opted);
        final russian = {...opted, 'locale': 'ru'};
        expect(await h.prefs(patch: 'locale: "ru"'), russian);
        expect(await h.prefs(), russian);
        expect(await h.prefs(actor: _a), other);
      },
    );

    test(
      'the review stays eligible until a verified email is available',
      () async {
        await h.configure();
        await h.submit();
        await h.pg.execute(
          "DELETE FROM account_verified_contact WHERE account_id = '$_b'",
        );
        await h.run(0);
        h.quiet();
        await h.verifyEmail();
        await h.run(1);
        h.take();
      },
    );

    test('daily review-only mail waits for the configured UTC hour', () async {
      await h.configure();
      await h.submit();
      await h.run(0, hour: 7);
      h.quiet();
      await h.run(0);
      h.take();
    });

    test(
      'a seen review outstanding at opt-in sends one line at the local hour even with no email categories',
      () async {
        await h.submit();
        final id = (await h.cards('statement_review_requested')).single;
        expect(
          await getIt<AttentionAckPort>().markSeen(accountId: _b, ids: [id]),
          1,
        );
        await h.configure(
          extra: ', tzOffsetMinutes: -120, emailCategories: []',
        );
        await h.run(0);
        h.quiet();
        await h.run(0, hour: 10);
        h.take();
      },
    );

    test(
      'daily mail combines ordinary items with reviews and holds the next review until day seven',
      () async {
        await h.configure();
        await h.submit();
        for (var day = 0; day <= 7; day++) {
          if (day == 1) await h.submit(from: _c, day: day);
          await h.ordinary(day);
          await h.run(day);
          h.take(ordinary: true, review: day == 0 || day == 7);
          await h.alignOrdinaryClock(day);
        }
        await h.run(7);
        h.quiet();
      },
    );

    for (final reviewFirst in [false, true]) {
      test(
        'weekly cadence also covers ${reviewFirst ? 'ordinary mail after a review' : 'reviews after ordinary mail'}',
        () async {
          await h.configure(cadence: 'weekly');
          if (reviewFirst) {
            await h.submit();
          } else {
            await h.ordinary(0);
          }
          await h.run(0);
          h.take(ordinary: !reviewFirst, review: reviewFirst);
          if (!reviewFirst) await h.alignOrdinaryClock(0);
          if (reviewFirst) {
            await h.ordinary(1);
          } else {
            await h.submit(day: 1);
          }
          for (var day = 1; day < 7; day++) {
            await h.run(day);
            h.quiet();
          }
          await h.run(7);
          h.take(ordinary: reviewFirst, review: !reviewFirst);
        },
      );
    }

    for (final (cadence, enabled) in [
      ('off', true),
      ('daily', false),
      ('weekly', false),
    ]) {
      test(
        '$cadence with review opt-in $enabled stays silent until both settings allow mail',
        () async {
          await h.configure(cadence: cadence, enabled: enabled);
          await h.submit();
          for (final day in [0, 1, 7, 14]) {
            await h.run(day);
            h.quiet();
          }
          await h.configure();
          await h.run(15);
          h.take();
        },
      );
    }

    test(
      'the all-mail link permanently clears the opt-in even if Daily is reselected',
      () async {
        await h.configure();
        await h.submit();
        await h.run(0);
        final mail = h.take();
        final url = mail.content.unsubscribeUrl;
        expect(mail.unsubscribe, url);
        expect(mail.rendered.text, contains(url));
        final token = Uri.parse(url).queryParameters['token']!;
        expect(
          await UnsubscribeCase(
            NotificationPreferenceRepository(f.db),
            _env,
          ).apply(token),
          'all',
        );
        final stopped = await h.prefs();
        expect(stopped['emailDigest'], 'off');
        expect(stopped['statementReviewDigest'], isFalse);
        await h.prefs(patch: 'emailDigest: "daily"');
        await h.submit(from: _c, day: 7);
        await h.run(7);
        h.quiet();
      },
    );

    test(
      'restoring visibility never resends covered revisions; editing starts a new review',
      () async {
        await h.configure();
        final first = await h.submit();
        await h.submit(from: _c);
        await h.run(0);
        h.take();
        await h.run(7);
        h.quiet();
        await f.disconnect(_a, _b);
        expect(
          await h.cards('statement_review_requested', day: 8),
          hasLength(1),
        );
        await f.trust(_a, _b);
        expect(
          await h.cards('statement_review_requested', day: 9),
          hasLength(2),
        );
        for (final day in [14, 21]) {
          await h.run(day);
          h.quiet();
        }
        final edited = await withClock(
          Clock.fixed(_at(22, 5)),
          () => h.author.edit(
            authorId: _a,
            statementId: first.statementId,
            baseRevisionId: first.revisionId,
            submissionKey: 'edited',
            text: 'Restored the whole collection.',
          ),
        );
        expect(edited.revisionId, isNot(first.revisionId));
        await h.run(22);
        h.take();
        await h.run(29);
        h.quiet();
      },
    );

    test(
      'two independent workers and fresh same-hour retries hand the summary off once',
      () async {
        await h.configure();
        await h.submit();
        await h.run(0, race: true);
        h.take();
        await h.run(0);
        await h.run(1);
        await h.run(7);
        h.quiet();
      },
    );

    test(
      'a lost review-only reply cannot cause another handoff in the same week',
      () async {
        await h.configure();
        await h.submit();
        h.transport.loseReply = true;
        await h.run(0);
        h.take();
        h.transport.loseReply = false;
        await h.run(0);
        for (var day = 1; day <= 7; day++) {
          await h.run(day);
          h.quiet();
        }
      },
    );

    for (final cadence in ['daily', 'weekly']) {
      test(
        '$cadence lost acknowledgement retries ordinary rows but never replays the review line',
        () async {
          await h.configure(cadence: cadence);
          await h.submit();
          await h.ordinary(0);
          h.transport.loseReply = true;
          await h.run(0);
          h.take(ordinary: true);
          expect(await h.emailed(), isNot(contains('connection-0')));
          h.transport.loseReply = false;
          await h.run(0);
          h.take(ordinary: true, review: false);
          await h.alignOrdinaryClock(0);
          await h.submit(from: _c, day: 1);
          for (var day = 1; day < 7; day++) {
            await h.run(day);
            h.quiet();
          }
          await h.run(7);
          h.take();
        },
      );
    }

    test(
      'snooze defers unsummarized reviews, not a second reminder after waking',
      () async {
        await h.configure(
          extra: ', snoozeUntil: "${_at(1, 12).toIso8601String()}"',
        );
        await h.submit();
        for (final day in [0, 1]) {
          await h.run(day);
          h.quiet();
        }
        await h.run(2);
        h.take();
        await h.prefs(patch: 'snoozeUntil: "${_at(10).toIso8601String()}"');
        await h.run(9);
        await h.run(11);
        h.quiet();
      },
    );

    for (final cause in ['lost trust', 'author block', 'subject block']) {
      test(
        'send-time $cause hides a previously delivered review without spending the weekly allowance',
        () async {
          final (from, to) = cause == 'author block' ? (_a, _b) : (_b, _a);
          Future<void> hide() => cause == 'lost trust'
              ? f.disconnect(from, to)
              : f.block(from, to);
          Future<void> restore() =>
              cause == 'lost trust' ? f.trust(from, to) : f.unblock(from, to);
          await h.submit();
          expect(await h.cards('statement_review_requested'), hasLength(1));
          await h.configure();
          await hide();
          expect(await h.cards('statement_review_requested'), isEmpty);
          await restore();
          expect(await h.cards('statement_review_requested'), hasLength(1));
          await hide();
          // No Activity read or worker reconciliation between revocation and send.
          await h.run(0);
          h.quiet();
          await restore();
          await h.run(1);
          h.take();
        },
      );
    }

    test(
      'a hidden review is not counted as covered by a visible peer’s summary',
      () async {
        await h.configure();
        await h.submit();
        await h.submit(from: _c);
        await f.block(_a, _b);
        await h.run(0);
        final first = h.take();
        await f.unblock(_a, _b);
        await h.run(1);
        h.quiet();
        await h.run(7);
        expect(h.take().rendered, first.rendered);
        await h.run(14);
        h.quiet();
      },
    );

    for (final state in ['approved', 'declined', 'withdrawn', 'expired']) {
      test(
        'a review $state before the hour is excluded without refreshing Activity',
        () async {
          await h.configure();
          final review = await h.submit();
          expect(await h.cards('statement_review_requested'), hasLength(1));
          final day = state == 'expired' ? 30 : 0;
          await withClock(Clock.fixed(_at(day, 7)), () async {
            if (state == 'withdrawn') {
              await h.author.withdraw(
                authorId: _a,
                statementId: review.statementId,
              );
            } else if (state != 'expired') {
              await getIt<StatementReviewCase>().decide(
                subjectId: _b,
                revisionId: review.revisionId,
                outcome: StatementOutcome.values.byName(state),
                note: _note,
              );
            }
          });
          await h.run(day);
          h.quiet();
          await h.submit(from: _c, day: day + 1);
          await h.run(day + 1);
          h.take();
        },
      );
    }

    test(
      'Later and the three-day return of a cooperation prompt never trigger a review digest',
      () async {
        await _finalize(h);
        const kind = 'feedback_prompt';
        final card = (await h.cards(kind)).single;
        await h.configure();
        await withClock(Clock.fixed(_at(0, 7)), () async {
          final action = await h.graph(_b, 'feedbackPromptLater', '''
mutation { feedbackPromptLater(cardId: "$card", actionKey: "later") }
''');
          expect(
            action,
            isA<String>().having((s) => s.isNotEmpty, 'action id', isTrue),
          );
        });
        for (var day = 0; day <= 3; day++) {
          expect(await h.cards(kind, day: day), day == 3 ? [card] : isEmpty);
          await h.run(day);
          h.quiet();
        }
        await h.submit(day: 4);
        await h.run(4);
        h.take();
      },
    );

    test(
      'statement review emails use the app vocabulary in English and Russian',
      () async {
        for (final locale in ['en', 'ru']) {
          if (locale == 'ru') {
            await f.reset();
            h = _Digest(f);
            await h.prepare();
          }
          await h.configure(locale: locale);
          await h.submit();
          await h.run(0);
          // take() also verifies that the delivered plain text and HTML both
          // contain this line and that it links to Activity.
          final mail = h.take(locale: locale);
          final review = mail.content.sections.single.entries.single;
          final label = switch (review) {
            EmailDigestLine(:final text) => text,
            EmailDigestGroup(:final lines) => lines.single,
          };
          expect(
            label.toLowerCase(),
            matches(locale == 'ru' ? 'записи' : r'\bstatements\b'),
            reason: '$locale review line',
          );
          if (locale == 'ru') {
            expect(label.toLowerCase(), isNot(contains('утверждени')));
          }
        }
      },
    );

    for (final locale in ['en', 'ru']) {
      test(
        '$locale subject, text, HTML and logs disclose neither details nor count on success or lost reply',
        () async {
          Future<RenderedEmail> deliver({
            required bool two,
            required bool fail,
          }) async {
            await _linkableRequest(h);
            final first = await h.submit(request: _request);
            final second = two ? await h.submit(from: _c) : null;
            // The same mailbox really contains a confidential return note.
            final reply = await h.submit(from: _b, subject: _a);
            await withClock(
              Clock.fixed(_at(0, 6)),
              () => getIt<StatementReviewCase>().decide(
                subjectId: _a,
                revisionId: reply.revisionId,
                outcome: StatementOutcome.approved,
                note: _note,
              ),
            );
            expect(await h.cards('statement_response'), hasLength(1));
            expect(
              await h.cards('statement_review_requested'),
              hasLength(two ? 2 : 1),
            );
            final linked = await getIt<StatementReviewCase>().readReview(
              subjectId: _b,
              revisionId: first.revisionId,
            );
            expect(linked.requestTitle, _title);
            await h.configure(locale: locale);
            h.transport.loseReply = fail;
            final logs = await _captureLogs(() => h.run(0));
            final body = h.take(locale: locale).rendered;
            final secrets = [
              _a,
              _c,
              authorName,
              _words,
              _otherWords,
              _request,
              _title,
              _note,
              for (final item in [first, ?second, reply]) ...[
                item.statementId,
                item.revisionId,
              ],
            ];
            expect(
              logs.toLowerCase(),
              isNot(
                matches(
                  r'(?:review|statement|pending|outstanding)[ _-]*(?:reviews?|count|total|size|items?)[" :=]+[12]\b',
                ),
              ),
            );
            for (final part in [body.subject, body.text, body.html, logs]) {
              for (final secret in secrets) {
                expect(
                  part.toLowerCase(),
                  isNot(contains(secret.toLowerCase())),
                );
              }
              expect(
                part.toLowerCase(),
                isNot(
                  matches(
                    r'(?:reviews?|statements?|провер\w*|отзыв\w*)[ :=]+[12]\b|\b[12] (?:pending |new |outstanding )?(?:reviews?|statements?|отзыв|утвержден)',
                  ),
                ),
              );
            }
            // Disallow a fixed count even when both bodies happen to agree.
            final visible = '${body.subject}\n${body.text}\n${body.html}'
                .replaceAll(RegExp(r'<[^>]+>|https?://\S+'), '');
            expect(
              visible.toLowerCase(),
              isNot(
                matches(
                  r'\b(?:one|two|[12]) (?:new |pending |outstanding )?(?:review|statement)|(?:один|одно|одна|два|две|\b[12]) (?:нов[а-я]+ )?(?:отзыв|утвержден|описан|заявлен|упоминан|провер)',
                ),
              ),
            );
            return body;
          }

          final one = await deliver(two: false, fail: false);
          for (final fail in [false, true]) {
            await f.reset();
            h = _Digest(f);
            await h.prepare();
            expect(await deliver(two: true, fail: fail), one);
          }
        },
      );
    }
  });
}

Future<String> _captureLogs(Future<void> Function() send) async {
  final lines = <String>[];
  final previous = Logger.root.level;
  Logger.root.level = Level.ALL;
  final records = Logger.root.onRecord.listen(
    (r) => lines.add('${r.message} ${r.object} ${r.error} ${r.stackTrace}'),
  );
  try {
    await runZoned(
      send,
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => lines.add(line),
      ),
    );
  } finally {
    Logger.root.level = previous;
    await records.cancel();
  }
  return lines.join('\n');
}

Future<void> _linkableRequest(_Digest h) => h.pg.execute('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('$_request', '$_d', '$_title', '', ${BeaconKind.request.value}, ${BeaconStatus.open.smallintValue}, false, now());
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$_request', '$_a', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted}),
       ('$_request', '$_b', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted})
''', queryMode: QueryMode.simple);

/// Produce a real prompt by closing a Request. The unrelated closure receipts
/// are not the subject of this test and have already been handled.
Future<void> _finalize(_Digest h) async {
  final before = StatementReviewDeliveryRepository.feedbackPromptCardsEnabled;
  addTearDown(
    () => StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = before,
  );
  StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = true;
  await h.f.trust(_a, _c);
  await h.pg.execute('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('$_request', '$_b', '$_title', '', ${BeaconKind.request.value}, ${BeaconStatus.reviewOpen.smallintValue}, false, now());
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$_request', '$_a', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted}),
       ('$_request', '$_c', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted});
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES ('$_request', 1, 0, now() - interval '3 days', now() + interval '4 days');
INSERT INTO public.beacon_closure_member (beacon_id, epoch, user_id, active_at_open)
VALUES ('$_request', 1, '$_a', true), ('$_request', 1, '$_c', true);
INSERT INTO public.beacon_closure_outcome (beacon_id, helper_id, outcome)
VALUES ('$_request', '$_a', 1), ('$_request', '$_c', 1)
''', queryMode: QueryMode.simple);
  await getIt<ClosureCase>().closeNow(
    authorId: _b,
    beaconId: _request,
    expectedEpoch: 1,
  );
  await h.pg.execute('''
UPDATE public.notification_outbox SET seen_at = now(), cleared_at = now(), clear_reason = 'sweep', emailed_at = now() - interval '10 days'
WHERE beacon_id = '$_request' AND presentation_key IN ('closure_finalized', 'closure_cancelled')
''');
  h.f.channels.emails.clear();
  await StatementReviewDeliveryRepository(h.f.db).reconcile([_a, _b, _c]);
}
