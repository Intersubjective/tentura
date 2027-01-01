@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/repository/attention_channel_delivery_repository.dart';
import 'package:tentura_server/data/repository/attention_repository.dart';
import 'package:tentura_server/data/repository/inbox_repository.dart';
import 'package:tentura_server/data/service/fcm_service.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/attention_ack_port.dart';
import 'package:tentura_server/domain/port/beacon_notification_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/port/user_trust_edge_repository_port.dart';
import 'package:tentura_server/domain/use_case/attention_channel_delivery_case.dart';
import 'package:tentura_server/domain/use_case/attention_sweep_case.dart';

import '../support/statement_visibility_fixture.dart';
import 'review_delivery_fixture.dart';

enum _Change {
  hidden,
  authorBlock,
  subjectBlock,
  approved,
  declined,
  edited,
  withdrawn,
  expired,
}

void main() {
  late ReviewDeliveryFixture f;
  setUpAll(() async {
    f = await ReviewDeliveryFixture.provision();
  });
  setUp(() => f.reset());

  Future<void> deliver(DateTime now, {String worker = 'sender'}) => withClock(
    Clock.fixed(now),
    () => getIt<AttentionChannelDeliveryCase>().runDue(
      workerId: worker,
      now: now,
    ),
  );

  Future<void> decide(
    StatementReceipt r,
    StatementOutcome outcome, {
    String? note,
  }) => f.reviews.decide(
    subjectId: b,
    revisionId: r.revisionId,
    outcome: outcome,
    note: note,
  );

  /// Returns the revision that replaces [r], if the change creates one.
  Future<StatementReceipt?> change(_Change state, StatementReceipt r) async {
    switch (state) {
      case _Change.hidden:
        await f.disconnect(a, b);
      case _Change.authorBlock:
        await f.block(a, b);
      case _Change.subjectBlock:
        await f.block(b, a);
      case _Change.approved:
        await decide(r, StatementOutcome.approved);
      case _Change.declined:
        await decide(r, StatementOutcome.declined);
      case _Change.edited:
        return f.edit(r);
      case _Change.withdrawn:
        await f.author.withdraw(authorId: a, statementId: r.statementId);
      case _Change.expired:
        // Time advances in the caller's clock, never by rewriting the row.
        break;
    }
    return null;
  }

  DateTime due(_Change? state, StatementReceipt r) => state == _Change.expired
      ? r.submittedAt.add(const Duration(days: 30))
      : DateTime.timestamp().add(const Duration(minutes: 5));

  group('For You review visibility', () {
    test(
      'only the subject gets one optional unread revision, not a My Desk obligation',
      () async {
        for (final (left, right) in requiredPairs) {
          await f.trust(left, right);
        }
        for (final account in [a, b, c]) {
          await f.empty(account);
        }
        final r = await f.send();
        await f.empty(a);
        await f.empty(c);
        await f.expectUnread();
        final id = await f.card(r);
        expect((await f.queued()).card, id);
        expect(await f.storedCards(), [id]);
      },
    );

    test(
      'restoring visibility reuses the unresolved card without another alert',
      () async {
        final r = await f.send();
        await f.empty();
        expect(await f.jobs(), isEmpty);
        await f.trust(a, b);
        final id = await f.card(r);
        await f.expectUnread();
        final alert = await f.queued();
        expect(alert.card, id);
        await f.disconnect(a, b);
        await f.empty();
        expect(await f.storedCards(), isEmpty);
        expect(
          await getIt<AttentionAckPort>().markSeen(accountId: b, ids: [id]),
          0,
        );
        await f.trust(a, b);
        await f.expectUnread();
        expect(await f.card(r), id);
        expect((await f.jobs()).map((j) => j.id), [alert.id]);
      },
    );

    for (final state in [
      _Change.hidden,
      _Change.authorBlock,
      _Change.subjectBlock,
    ]) {
      for (final summaryFirst in [false, true]) {
        final first = summaryFirst ? 'summary' : 'list';
        test(
          '$first read alone applies ${state.name} and its reversal',
          () async {
            final r = await f.send();
            for (final account in [a, b, c]) {
              await f.empty(account);
            }
            // Writer-only mutations: no application change handler, no worker.
            await f.trust(a, b);
            if (summaryFirst) await f.expectUnread();
            final id = await f.card(r);
            if (!summaryFirst) await f.expectUnread();
            await change(state, r);
            if (summaryFirst) {
              expect(await f.summary(), const AttentionSurfaceSummary());
            }
            for (final account in [b, a, c]) {
              await f.empty(account);
            }
            switch (state) {
              case _Change.hidden:
                await f.trust(a, b);
              case _Change.authorBlock:
                await f.unblock(a, b);
              case _Change.subjectBlock:
                await f.unblock(b, a);
              case _Change.approved ||
                  _Change.declined ||
                  _Change.edited ||
                  _Change.withdrawn ||
                  _Change.expired:
                fail('Unexpected visibility transition');
            }
            if (summaryFirst) await f.expectUnread();
            expect(await f.card(r), id);
            if (!summaryFirst) await f.expectUnread();
            expect(await f.jobs(), hasLength(1));
          },
        );
      }
    }

    test(
      'only a submission about a registered other person can enter the queue',
      () async {
        await f.trust(a, b);
        await f.author.publish(
          authorId: a,
          subjectId: a,
          text: 'I restore artwork.',
          submissionKey: 'self',
        );
        await f.author.submit(
          authorId: a,
          subjectId: 'Uunlisted0001',
          text: wording,
          submissionKey: 'unlisted',
        );
        for (final account in [a, b, c]) {
          await f.empty(account);
        }
        expect(await f.jobs(), isEmpty);
        final r = await f.send();
        expect((await f.queued()).card, await f.card(r));
      },
    );
  });

  group('Exact revision lifetime', () {
    for (final state in [
      _Change.approved,
      _Change.declined,
      _Change.withdrawn,
      _Change.expired,
    ]) {
      test(
        '${state.name} removes the card and restores all counters',
        () async {
          await f.trust(a, b);
          final r = await f.send();
          final id = await f.card(r);
          await f.expectUnread();
          final now = due(state, r);
          if (state == _Change.expired) {
            await withClock(
              Clock.fixed(now.subtract(const Duration(microseconds: 1))),
              () async {
                expect(await f.card(r), id);
                await f.expectUnread();
              },
            );
          }
          await change(state, r);
          await withClock(Clock.fixed(now), () async {
            await f.empty();
            expect(
              await getIt<AttentionAckPort>().markSeen(accountId: b, ids: [id]),
              0,
            );
          });
        },
      );
    }

    test(
      'time spent invisible counts toward the thirty days from submission',
      () async {
        final r = await f.send();
        final expiry = due(_Change.expired, r);
        await withClock(
          Clock.fixed(expiry.subtract(const Duration(minutes: 1))),
          () async {
            await f.empty();
            await f.trust(a, b);
            await f.expectUnread();
            await f.card(r);
          },
        );
        await withClock(Clock.fixed(expiry), () async => f.empty());
      },
    );

    test(
      'a submission never visible to its subject still expires thirty days after it was sent',
      () async {
        final r = await f.send();
        final expiry = due(_Change.expired, r);
        // A newer submission by someone else stays pending, so the delivery
        // that must skip the expired one is known to have run.
        final newer = await withClock(
          Clock.fixed(r.submittedAt.add(const Duration(days: 1))),
          () => f.author.submit(
            authorId: d,
            subjectId: b,
            text: editedWording,
            submissionKey: 'newer',
          ),
        );
        await withClock(Clock.fixed(expiry), () async {
          await f.empty();
          await f.trust(a, b);
          await f.trust(d, b);
          await f.expectUnread();
          final id = await f.card(newer);
          expect(await f.storedCards(), [id]);
          expect((await f.queued()).card, id);
          await expectLater(
            f.reviews.readReview(subjectId: b, revisionId: r.revisionId),
            throwsA(isA<IdNotFoundException>()),
          );
        });
      },
    );

    test(
      'a change to approved text gets its own unread card and alert',
      () async {
        await f.trust(a, b);
        final original = await f.send();
        final first = await f.card(original);
        await decide(original, StatementOutcome.approved);
        await f.empty();
        final replacement = await f.edit(original);
        final second = await f.card(replacement);
        expect(second, isNot(first));
        await f.expectUnread();
        expect((await f.jobs()).where((j) => j.card == second), hasLength(1));
        await decide(replacement, StatementOutcome.declined);
        await f.empty();
      },
    );

    test(
      'editing replaces the pending revision with one new card and one fresh alert',
      () async {
        await f.trust(a, b);
        final original = await f.send();
        final first = await f.card(original);
        expect((await f.queued()).card, first);
        final replacement = await f.edit(original);
        final second = await f.card(replacement);
        expect(second, isNot(first));
        await f.expectUnread();
        // Whether the superseded job is kept or deleted is an implementation
        // choice; the authorization suite proves that it cannot be sent.
        final alerts = (await f.jobs()).map((j) => j.card);
        expect(alerts.where((card) => card == second), hasLength(1));
        expect(alerts.where((card) => card != second), everyElement(first));
        await decide(replacement, StatementOutcome.approved);
        await f.empty();
      },
    );
  });

  group('Committed changes before any subject read', () {
    test(
      'an invisible submission is silent; a visible submission invalidates only its subject',
      () async {
        await f.trust(a, b);
        await f.drain();
        final hidden = await f.author.submit(
          authorId: a,
          subjectId: c,
          text: wording,
          submissionKey: 'hidden',
        );
        expect(
          await f.events(),
          isEmpty,
          reason: 'No hint even to the hidden subject',
        );
        expect(await f.jobs(), isEmpty);
        final r = await f.send();
        await f.expectInvalidation(r);
        expect((await f.queued()).recipient, b);
        await f.empty(hidden.subjectId);
      },
    );

    test(
      'trust formation and loss publish and hide a receipt without polling',
      () async {
        final edges = getIt<UserTrustEdgeRepositoryPort>();
        Future<void> vote(String from, String to, int amount) =>
            edges.setVoteAmountAndApplyEvidence(
              subjectUserId: from,
              objectUserId: to,
              newAmount: amount,
            );
        await f.trust(b, c);
        await f.trust(a, c);
        await vote(a, b, 1);
        final r = await f.send();
        expect(await f.storedCards(), isEmpty);
        await f.drain();
        await vote(b, a, 1);
        await f.expectInvalidation(r);
        final job = await f.queued();
        expect(await f.storedCards(), [job.card]);
        await vote(b, a, 0);
        await f.expectInvalidation(r, hidden: true);
        expect(await f.storedCards(), isEmpty);
        await vote(b, a, 1);
        await f.expectInvalidation(r);
        expect(await f.storedCards(), [job.card]);
        expect((await f.jobs()).map((j) => j.id), [job.id]);
      },
    );

    for (final (from, to) in [(a, b), (b, a)]) {
      test(
        'a block by ${label(from)} hides and unblocking restores the same receipt without polling',
        () async {
          final blocks = getIt<UserBlockRepositoryPort>();
          await f.trust(a, b);
          final r = await f.send();
          final job = await f.queued();
          expect(await f.storedCards(), [job.card]);
          await f.drain();
          await blocks.block(blockerId: from, blockedId: to, cascadeMode: 0);
          await f.expectInvalidation(r, hidden: true);
          expect(await f.storedCards(), isEmpty);
          await blocks.unblock(blockerId: from, blockedId: to);
          await f.expectInvalidation(r);
          expect(await f.storedCards(), [job.card]);
          expect((await f.jobs()).map((j) => j.id), [job.id]);
        },
      );
    }
  });

  test(
    'concurrent reconciliation and replayed delivery on two connections send only once',
    () async {
      final r = await f.send();
      await f.trust(a, b);
      final ids = await Future.wait([f.card(r), f.card(r, secondDevice: true)]);
      expect(ids.first, ids.last);
      expect(await f.card(r), ids.first);
      expect(await f.storedCards(), [ids.first]);
      final job = await f.queued();
      final now = due(null, r);
      final other = AttentionChannelDeliveryCase(
        AttentionChannelDeliveryRepository(f.db),
        getIt<BeaconNotificationPort>(),
      );
      await Future.wait([
        deliver(now),
        other.runDue(workerId: 'second', now: now),
      ]);
      await deliver(now.add(const Duration(hours: 1)), worker: 'replay');
      expect(f.devices.sent, hasLength(1));
      expect(f.devices.emails, 0);
      expect((await f.jobs()).map((j) => j.id), [job.id]);
      expect(await f.card(r), job.card);
    },
  );

  group('Generic review pushes', () {
    for (final locale in ['en', 'ru']) {
      for (final safe in [false, true]) {
        test(
          '$locale, lock-screen safe $safe: no attribution, wording, note or Request data',
          () async {
            await f.trust(a, b);
            await f.shareRequest();
            await f.pg.execute('''
INSERT INTO public.notification_preference (account_id, locale, lock_screen_safe)
VALUES ('$b', '$locale', $safe)
ON CONFLICT (account_id) DO UPDATE SET locale = EXCLUDED.locale,
  lock_screen_safe = EXCLUDED.lock_screen_safe
''');
            // Give this same statement a real confidential response before the
            // replacement revision. It must not be copied from the old decision.
            final old = await f.send(linkedRequest: requestId);
            final first = await f.queued();
            await decide(old, StatementOutcome.declined, note: privateNote);
            expect(
              await f.reviews.readResponse(
                viewerId: a,
                revisionId: old.revisionId,
              ),
              privateNote,
            );
            final r = await f.edit(old, linkedRequest: requestId);
            final review = await f.reviews.readReview(
              subjectId: b,
              revisionId: r.revisionId,
            );
            expect(review.requestTitle, requestTitle);
            // The return note alerts the author; only the subject's own alerts
            // are about a review.
            f.devices.recipients = {a, b};
            final jobs = (await f.jobs()).where((j) => j.recipient == b);
            final alert = jobs.singleWhere((j) => j.id != first.id);
            expect(alert.recipient, b);
            for (final job in [first, ...jobs]) {
              _generic(job.payload);
            }
            // Claims are throttled to one per account. A stale first job may
            // still need claiming, but must never go out.
            final now = due(null, r);
            await deliver(now);
            await deliver(now.add(const Duration(minutes: 5)));
            expect(f.devices.emails, 0);
            expect(f.devices.sentTo(b), hasLength(1));
            final push = f.devices.sentTo(b).single;
            expect(push.title, isNotEmpty);
            expect(push.body, isNotEmpty);
            expect(
              push.body,
              matches(
                locale == 'ru' ? RegExp('[А-Яа-яЁё]') : RegExp('[A-Za-z]'),
              ),
            );
            expect(push.actionUrl, isNotEmpty);
            _generic(
              jsonEncode(
                buildFcmMessagePayload(fcmToken: 'device-$b', message: push),
              ),
            );
            _generic('${push.entityLabel} ${push.eventSentence}');
            // The one push is the replacement's, not the declined revision's.
            final target = ReviewDeliveryFixture.linkIds(
              push.actionUrl!,
            ).intersection({alert.card, r.revisionId});
            expect(target, isNotEmpty);
          },
        );
      }
    }
  });

  test(
    'logs of a submission, failed and successful push and decision hold no content or author name',
    () async {
      const probe = 'log capture is live';
      final logs = await f.logsOf(() async {
        Logger('review delivery').fine(probe);
        await f.trust(a, b);
        await f.shareRequest();
        final r = await f.send(linkedRequest: requestId);
        await f.queued();
        await f.card(r);
        final now = due(null, r);
        f.devices.offline = true;
        await deliver(now);
        expect(f.devices.sent, isEmpty);
        f.devices.offline = false;
        await deliver(now.add(const Duration(hours: 1)));
        expect(f.devices.sent, hasLength(1));
        await decide(r, StatementOutcome.declined, note: privateNote);
        await f.empty();
      });
      expect(logs, contains(probe));
      _noContent(logs);
    },
  );

  group('Authorization at send', () {
    for (final state in <_Change?>[null, ..._Change.values]) {
      test(
        '${state?.name ?? 'unchanged'} after queueing: ${state == null ? 'send once' : 'suppress permanently'}',
        () async {
          await f.trust(a, b);
          final r = await f.send();
          final job = await f.queued();
          if (state != null) await change(state, r);
          final now = due(state, r);
          if (state == _Change.edited) {
            // Isolate the old job: the new revision is independently eligible.
            await f.pg.execute(
              Sql.named(
                'UPDATE public.attention_channel_delivery SET available_at = @later WHERE id <> @id',
              ),
              parameters: {
                'id': job.id,
                'later': now.add(const Duration(days: 2)),
              },
            );
          }
          // A decision suppresses the review alert but independently notifies
          // the author, even when the subject did not attach a note.
          final decided =
              state == _Change.approved || state == _Change.declined;
          if (decided) f.devices.recipients = {a};
          await deliver(now);
          expect(f.devices.sentTo(b), hasLength(state == null ? 1 : 0));
          expect(f.devices.sentTo(a), hasLength(decided ? 1 : 0));
          Future<ReviewJob?> stored() async =>
              (await f.jobs()).where((j) => j.id == job.id).singleOrNull;
          final after = await stored();
          if (state == _Change.hidden) await f.trust(a, b);
          if (state == _Change.authorBlock) await f.unblock(a, b);
          if (state == _Change.subjectBlock) await f.unblock(b, a);
          if (state == _Change.hidden ||
              state == _Change.authorBlock ||
              state == _Change.subjectBlock) {
            expect(await f.card(r), job.card);
            expect(
              (await f.jobs()).where((j) => j.id != job.id),
              isEmpty,
              reason: 'A suppressed alert is not queued again',
            );
          }
          await deliver(now.add(const Duration(hours: 1)), worker: 'later');
          expect(f.devices.sentTo(b), hasLength(state == null ? 1 : 0));
          expect(f.devices.sentTo(a), hasLength(decided ? 1 : 0));
          expect(f.devices.emails, 0);
          // The job may be kept or deleted, but no worker takes it again.
          expect((await stored())?.attempts, after?.attempts);
        },
      );
    }
  });

  group('Opening a review from Activity or its push', () {
    Future<VisibleStatementRevision> open(String viewer, String id) =>
        f.reviews.readReview(subjectId: viewer, revisionId: id);

    /// The client-visible error, with the ID the caller itself supplied
    /// masked: echoing that ID back tells the caller nothing new.
    Future<String> denied(String viewer, String id) async {
      try {
        await open(viewer, id);
      } on IdNotFoundException catch (error) {
        final shown = jsonEncode(error.toMap).replaceAll(id, '<requested>');
        _generic(shown);
        for (final state in [
          'pending',
          'hidden',
          'block',
          'approved',
          'declined',
          'edited',
          'superseded',
          'withdrawn',
          'expired',
        ]) {
          expect(shown.toLowerCase(), isNot(contains(state)));
        }
        return shown;
      }
      fail('A stale or unauthorized ID opened a review');
    }

    for (final state in _Change.values) {
      test(
        '${state.name}: saved targets reveal no more than an unknown ID',
        () async {
          await f.trust(a, b);
          final r = await f.send();
          final id = await f.card(r);
          await deliver(due(null, r));
          expect(f.devices.sent, hasLength(1));
          final target = ReviewDeliveryFixture.linkIds(
            f.devices.sent.single.actionUrl!,
          ).intersection({id, r.revisionId});
          expect(
            target,
            isNotEmpty,
            reason: 'Push must address this exact review',
          );
          final missing = await denied(b, 'R0123456789ab');
          for (final key in {r.revisionId, ...target}) {
            final item = await open(b, key);
            expect(item.revisionId, r.revisionId);
            expect(item.authorId, a);
            expect(item.text, wording);
            expect(item.review, isNull);
          }
          for (final other in [a, c]) {
            for (final key in {id, r.revisionId}) {
              expect(await denied(other, key), missing);
            }
          }
          final replacement = await change(state, r);
          await withClock(Clock.fixed(due(state, r)), () async {
            expect(await denied(b, id), missing);
            // An approved revision is published wording, no longer a pending
            // review. d05_decisions_pg_test.dart owns who may open it by
            // revision ID; here only its Activity card must stop resolving.
            if (state != _Change.approved) {
              expect(await denied(b, r.revisionId), missing);
            }
            if (replacement == null) {
              await f.empty();
            } else {
              // An edit leaves one card: the new revision's.
              expect(await f.card(replacement), isNot(id));
              await f.expectUnread();
            }
          });
        },
      );
    }
  });

  test(
    'seen syncs across devices and visibility changes; Dismiss all still permits approval',
    () async {
      await f.trust(a, b);
      final r = await f.send();
      final id = await f.card(r);
      final ack = getIt<AttentionAckPort>();
      expect(await ack.markSeen(accountId: c, ids: [id]), 0);
      await f.expectUnread();
      expect(await ack.markSeen(accountId: b, ids: [id]), 1);
      Future<void> seenOnOtherDevice() async {
        expect(await f.card(r, secondDevice: true, seen: true), id);
        final summary = await AttentionRepository(
          f.db,
        ).surfaceSummary(accountId: b);
        expect(summary.historySummary.unreadTotal, 0);
        expect(summary.historySummary.needsYouTotal, 0);
      }

      await seenOnOtherDevice();
      await f.disconnect(a, b);
      await f.empty();
      await f.trust(a, b);
      await seenOnOtherDevice();
      await getIt<AttentionSweepCase>().dismissAll(
        accountId: b,
        operationId: 'OPseenreview',
      );
      await seenOnOtherDevice();
      await decide(r, StatementOutcome.approved);
      expect(await InboxRepository(f.db).fetchByUserId(b), isEmpty);
      final approved = await f.reviews.readReview(
        subjectId: b,
        revisionId: r.revisionId,
      );
      expect(approved.text, wording);
      expect(approved.review?.outcome, StatementOutcome.approved);
    },
  );
}

void _generic(String text) {
  _noContent(text);
  for (final id in [a, requestId]) {
    expect(text.toLowerCase(), isNot(contains(id.toLowerCase())));
  }
}

void _noContent(String text) {
  for (final secret in [
    authorName,
    wording,
    editedWording,
    'azurite',
    'obsidian',
    privateNote,
    'сапфиры',
    requestTitle,
    'Malachite',
  ]) {
    expect(text.toLowerCase(), isNot(contains(secret.toLowerCase())));
  }
}
