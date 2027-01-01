@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/repository/agent_attention_repository.dart';
import 'package:tentura_server/data/service/fcm_service.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/attention_ack_port.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/port/statement_moderation_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/port/statement_review_delivery_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/port/user_trust_edge_repository_port.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';

import '../support/statement_visibility_fixture.dart';
import 'response_delivery_fixture.dart';
import 'review_delivery_fixture.dart';

const _otherNote = 'Второе письмо про топаз.';
const _tick = Duration(microseconds: 1);

/// The ways in which A and B stop seeing each other.
enum _Loss { trust, authorBlock, subjectBlock }

enum _Closed { edited, withdrawn, expired }

void main() {
  late ReviewDeliveryFixture f;
  late ResponseDelivery notes;
  setUpAll(() async {
    f = await ReviewDeliveryFixture.provision();
    notes = ResponseDelivery(f);
  });
  setUp(() => notes.reset());

  Future<int> markSeen(String account, String id) =>
      getIt<AttentionAckPort>().markSeen(accountId: account, ids: [id]);

  /// Writer-only changes: no application change handler, no worker.
  Future<void> lose(_Loss loss) => switch (loss) {
    _Loss.trust => f.disconnect(a, b),
    _Loss.authorBlock => f.block(a, b),
    _Loss.subjectBlock => f.block(b, a),
  };

  Future<void> regain(_Loss loss) => switch (loss) {
    _Loss.trust => f.trust(a, b),
    _Loss.authorBlock => f.unblock(a, b),
    _Loss.subjectBlock => f.unblock(b, a),
  };

  /// The same changes as the people make them, through the application.
  Future<void> commit(_Loss loss, {required bool visible}) async {
    final (from, to) = loss == _Loss.authorBlock ? (a, b) : (b, a);
    if (loss == _Loss.trust) {
      if (!visible) {
        await f.trust(b, c);
        await f.trust(a, c);
      }
      await getIt<UserTrustEdgeRepositoryPort>().setVoteAmountAndApplyEvidence(
        subjectUserId: from,
        objectUserId: to,
        newAmount: visible ? 1 : 0,
      );
      return;
    }
    final blocks = getIt<UserBlockRepositoryPort>();
    if (visible) {
      await blocks.unblock(blockerId: from, blockedId: to);
    } else {
      await blocks.block(blockerId: from, blockedId: to, cascadeMode: 0);
    }
  }

  Future<List<String>> decisions() async => [
    for (final row in await f.pg.execute('''
SELECT revision_id || ' ' || decision FROM public.statement_decision
'''))
      row.single! as String,
  ];

  group('A return note in Activity', () {
    for (final outcome in StatementOutcome.values) {
      test(
        '${outcome.name} with a note gives only the author one optional unread item',
        () async {
          for (final (left, right) in requiredPairs) {
            await f.trust(left, right);
          }
          final r = await f.send();
          await f.empty(a);
          await f.drain();
          await notes.decide(r, outcome: outcome);
          // Written with the decision, before anybody reads.
          final stored = await notes.stored();
          expect(stored, hasLength(1));
          await notes.expectInvalidation(r, {a, b});
          expect(await notes.item(r), stored.single);
          expect((await notes.alerts()).single.card, stored.single);
          for (final other in [b, c]) {
            final shown = await notes.activity(other);
            expect(shown.inbox, isEmpty);
            expect(shown.feed.page.items, isEmpty);
            await notes.expectNothingUnread(other);
            expect(await notes.stored(other), isEmpty);
          }
          expect(await notes.alerts(c), isEmpty);
        },
      );

      for (final (form, blank) in [
        ('omitted', null),
        ('empty', ''),
        ('whitespace-only', ' \n\t '),
      ]) {
        test(
          '${outcome.name} with an $form note sends the decision exactly once',
          () async {
            await f.trust(a, b);
            final r = await f.send();
            await f.drain();
            await notes.decide(r, outcome: outcome, note: blank);
            await notes.expectInvalidation(r, {a, b});
            await notes.decide(r, outcome: outcome, note: blank);
            final receipt = await notes.item(r);
            expect((await notes.alerts()).single.card, receipt);
            await notes.expectOpens(r, [receipt], outcome: outcome, note: '');
          },
        );
      }
    }

    test('seeing the item ends its count but keeps it listed', () async {
      await f.trust(a, b);
      final r = await f.send();
      await notes.decide(r);
      final id = await notes.item(r);
      for (final other in [b, c]) {
        expect(await markSeen(other, id), 0);
      }
      expect(await notes.item(r), id);
      expect(await markSeen(a, id), 1);
      expect(await notes.item(r, seen: true), id);
    });
  });

  group('Repeated decisions', () {
    test(
      'retries, catch-up runs and reads keep one item and one alert',
      () async {
        await f.trust(a, b);
        final r = await f.send();
        await notes.decide(r);
        final id = await notes.item(r);
        final alert = (await notes.alerts()).single;
        for (var i = 0; i < 2; i++) {
          await notes.decide(r);
          await getIt<StatementReviewDeliveryPort>().reconcileAll();
          expect(await notes.stored(), [id]);
          expect(await notes.item(r), id);
        }
        expect(await notes.alerts(), [alert]);
      },
    );

    test('simultaneous identical decisions deliver one item', () async {
      await f.trust(a, b);
      final r = await f.send();
      await Future.wait([for (var i = 0; i < 4; i++) notes.decide(r)]);
      final id = await notes.item(r);
      expect(await notes.stored(), [id]);
      expect((await notes.alerts()).single.card, id);
    });

    for (final (change, outcome, note) in [
      ('outcome', StatementOutcome.declined, privateNote),
      ('note', StatementOutcome.approved, _otherNote),
      ('missing note', StatementOutcome.approved, null),
    ]) {
      test(
        'a retry with a different $change is refused and changes nothing',
        () async {
          await f.trust(a, b);
          final r = await f.send();
          await notes.decide(r);
          final id = await notes.item(r);
          final alerts = await notes.alerts();
          await expectLater(
            notes.decide(r, outcome: outcome, note: note),
            throwsA(isA<ExceptionBase>()),
          );
          expect(await notes.item(r), id);
          expect(await notes.alerts(), alerts);
          await notes.expectOpens(r, [id]);
        },
      );
    }

    test(
      'a note that cannot be saved leaves no decision, item or alert',
      () async {
        await f.trust(a, b);
        final r = await f.send();
        await f.pg.execute(r'''
CREATE FUNCTION public.refuse_response() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'Note storage unavailable';
END $$
''');
        await f.pg.execute('''
CREATE TRIGGER refuse_response BEFORE INSERT ON public.statement_response
FOR EACH ROW EXECUTE FUNCTION public.refuse_response()
''');
        try {
          await expectLater(notes.decide(r), throwsA(anything));
        } finally {
          await f.pg.execute('DROP FUNCTION public.refuse_response() CASCADE');
        }
        expect(await decisions(), isEmpty);
        expect(await notes.storedNotes(), 0);
        expect(await notes.stored(), isEmpty);
        await f.empty(a);
        expect(await notes.alerts(), isEmpty);
        // The review is still pending, so the same command works afterwards.
        await f.card(r);
        await notes.decide(r);
        final id = await notes.item(r);
        expect((await notes.alerts()).single.card, id);
      },
    );
  });

  group('The reviewed revision', () {
    test(
      'declining a replacement notifies the author even without a note',
      () async {
        await f.trust(a, b);
        final first = await f.send();
        await notes.decide(first);
        final replacement = await f.edit(first);
        await notes.decide(
          replacement,
          outcome: StatementOutcome.declined,
          note: null,
        );
        final receipts = await notes.items([first, replacement]);
        await notes.expectOpens(
          replacement,
          [receipts.last],
          outcome: StatementOutcome.declined,
          text: editedWording,
          note: '',
        );
        expect(
          (await notes.alerts()).map((j) => j.card),
          unorderedEquals(receipts),
        );
        expect(await notes.alerts(c), isEmpty);
      },
    );

    test(
      'an edit keeps the old response, and a note on the new wording adds another',
      () async {
        await f.trust(a, b);
        final first = await f.send();
        await notes.decide(first, outcome: StatementOutcome.declined);
        final id = await notes.item(first);
        final second = await f.edit(first);
        expect(await notes.item(first), id);
        await notes.expectOpens(
          first,
          [id],
          outcome: StatementOutcome.declined,
        );
        await notes.decide(second, note: _otherNote);
        final ids = await notes.items([first, second]);
        expect(ids.first, id);
        await notes.expectOpens(
          first,
          [id],
          outcome: StatementOutcome.declined,
        );
        await notes.expectOpens(
          second,
          [ids.last],
          text: editedWording,
          note: _otherNote,
        );
        expect(
          (await notes.alerts()).map((j) => j.card),
          unorderedEquals(ids),
        );
      },
    );

    for (final (change, act)
        in <(String, Future<void> Function(StatementReceipt))>[
          (
            'withdrawing the statement',
            (r) => f.author.withdraw(authorId: a, statementId: r.statementId),
          ),
          (
            'removing the approval',
            (r) => f.reviews.remove(subjectId: b, revisionId: r.revisionId),
          ),
        ]) {
      test('$change does not retract a delivered note', () async {
        await f.trust(a, b);
        final r = await f.send();
        await notes.decide(r);
        final id = await notes.item(r);
        await act(r);
        expect(await notes.item(r), id);
        await notes.expectOpens(r, [id]);
      });
    }

    for (final state in _Closed.values) {
      test('a note on an already ${state.name} revision is refused', () async {
        await notes.expectDeliveryWorks();
        await f.trust(a, b);
        final r = await f.send();
        var now = DateTime.timestamp();
        switch (state) {
          case _Closed.edited:
            await f.edit(r);
          case _Closed.withdrawn:
            await f.author.withdraw(authorId: a, statementId: r.statementId);
          case _Closed.expired:
            now = r.expiresAt!;
        }
        await withClock(Clock.fixed(now), () async {
          await expectLater(notes.decide(r), throwsA(isA<ExceptionBase>()));
          expect(await notes.stored(), isEmpty);
          await f.empty(a);
        });
        expect(await notes.alerts(), isEmpty);
      });
    }

    test(
      'a note given in the last moment before expiry outlives the review period',
      () async {
        await f.trust(a, b);
        final r = await f.send();
        final expiry = r.expiresAt!;
        await withClock(
          Clock.fixed(expiry.subtract(_tick)),
          () => notes.decide(r),
        );
        await withClock(
          Clock.fixed(expiry.add(const Duration(days: 1))),
          () async {
            await getIt<StatementReviewDeliveryPort>().reconcileAll();
            final id = await notes.item(r);
            await notes.expectOpens(r, [id]);
          },
        );
      },
    );
  });

  group('Losing and regaining sight of each other', () {
    for (final loss in _Loss.values) {
      for (final seen in [false, true]) {
        test(
          '${loss.name} hides ${seen ? 'a seen' : 'an unseen'} item and its return restores it, without a read',
          () async {
            await f.trust(a, b);
            final r = await f.send();
            await notes.decide(r);
            final id = await notes.item(r);
            if (seen) expect(await markSeen(a, id), 1);
            final alerts = await notes.alerts();
            await f.drain();
            await commit(loss, visible: false);
            expect(await notes.stored(), isEmpty);
            await notes.expectInvalidation(r, {a});
            await f.empty(a);
            expect(await markSeen(a, id), 0);
            await f.drain();
            await commit(loss, visible: true);
            expect(await notes.stored(), [id]);
            await notes.expectInvalidation(r, {a});
            expect(await notes.item(r, seen: seen), id);
            expect(await notes.alerts(), alerts);
          },
        );
      }

      test(
        'a note sent after ${loss.name} is refused and never delivered',
        () async {
          await f.trust(a, b);
          final r = await f.send();
          await lose(loss);
          await expectLater(notes.decide(r), throwsA(isA<ExceptionBase>()));
          expect(await notes.storedNotes(), 0);
          await regain(loss);
          await getIt<StatementReviewDeliveryPort>().reconcileAll();
          expect(await notes.stored(), isEmpty);
          await f.empty(a);
          expect(await notes.alerts(), isEmpty);
          // The review itself is unharmed: once visible, the note goes out.
          await notes.decide(r);
          await notes.item(r);
        },
      );
    }

    test('erasing a hidden note emits nothing', () async {
      await f.trust(a, b);
      final r = await f.send();
      await notes.decide(r);
      await notes.item(r);
      await commit(_Loss.trust, visible: false);
      expect(await notes.stored(), isEmpty);
      final end = await notes.retentionEnd();
      await f.drain();
      await getIt<StatementModerationPort>().deleteExpired(end);
      await getIt<StatementReviewDeliveryPort>().reconcileAll();
      expect(await notes.storedNotes(), 0);
      await notes.expectInvalidation(r, {});
      await commit(_Loss.trust, visible: true);
      await f.empty(a);
    });
  });

  group('Opening a response', () {
    for (final outcome in StatementOutcome.values) {
      test(
        'the author opens the ${outcome.name} wording and note from the item, the revision and the push',
        () async {
          await f.trust(a, b);
          final r = await f.send();
          await notes.decide(r, outcome: outcome);
          final id = await notes.item(r);
          await notes.deliver(
            DateTime.timestamp().add(const Duration(minutes: 5)),
          );
          final link = ReviewDeliveryFixture.linkIds(
            f.devices.sentTo(a).single.actionUrl!,
          ).intersection({id, r.revisionId});
          expect(link, isNotEmpty, reason: 'The push addresses this response');
          await notes.expectOpens(r, [id, ...link], outcome: outcome);
        },
      );
    }

    for (final loss in _Loss.values) {
      test(
        'after ${loss.name} a saved ID tells no more than an unknown one, to anybody',
        () async {
          for (final (left, right) in requiredPairs) {
            await f.trust(left, right);
          }
          final r = await f.send();
          await notes.decide(r);
          final id = await notes.item(r);
          await notes.expectOpens(r, [id]);
          final unknown = await notes.refusal(a, unknownResponse);
          _expectSecret(unknown, [..._content, b]);
          for (final saved in [id, r.revisionId]) {
            for (final other in [b, c]) {
              expect(await notes.refusal(other, saved), unknown);
            }
          }
          await lose(loss);
          for (final saved in [id, r.revisionId]) {
            for (final viewer in [a, b, c]) {
              expect(await notes.refusal(viewer, saved), unknown);
            }
          }
          await f.empty(a);
          for (final viewer in [a, b, c]) {
            expect(await markSeen(viewer, id), 0);
          }
          await regain(loss);
          await notes.expectOpens(r, [id]);
        },
      );
    }

    test('a decision without a note stays private to the author', () async {
      await f.trust(a, b);
      final r = await f.send();
      await notes.decide(r, note: null);
      expect(
        await notes.refusal(c, r.revisionId),
        await notes.refusal(c, unknownResponse),
      );
    });
  });

  group('The alert of a response', () {
    final due = DateTime.timestamp().add(const Duration(minutes: 5));

    test('is sent once while the pair can see each other', () async {
      await f.trust(a, b);
      final r = await f.send();
      await notes.decide(r);
      await notes.item(r);
      await notes.deliver(due);
      await notes.deliver(due.add(const Duration(hours: 1)), worker: 'later');
      expect(f.devices.sentTo(a), hasLength(1));
      expect(f.devices.sentTo(b), isEmpty);
    });

    for (final loss in _Loss.values) {
      test(
        '${loss.name} before the send cancels it for good',
        () async {
          await f.trust(a, b);
          final r = await f.send();
          await notes.decide(r);
          expect(await notes.alerts(), hasLength(1));
          await lose(loss);
          await notes.deliver(due);
          expect(f.devices.pushTargets, isEmpty);
          await regain(loss);
          await notes.deliver(
            due.add(const Duration(hours: 1)),
            worker: 'later',
          );
          expect(f.devices.pushTargets, isEmpty);
          await notes.item(r);
          expect(await notes.unsentAlerts(), 0);
        },
      );
    }

    test('is not sent once the note has been erased', () async {
      await f.trust(a, b);
      final r = await f.send();
      await notes.decide(r);
      expect(await notes.alerts(), hasLength(1));
      await getIt<StatementModerationPort>().deleteExpired(
        await notes.retentionEnd(),
      );
      await notes.deliver(due);
      await notes.deliver(due.add(const Duration(hours: 1)), worker: 'later');
      expect(f.devices.pushTargets, isEmpty);
      expect(await notes.unsentAlerts(), 0);
    });

    for (final locale in ['en', 'ru']) {
      for (final safe in [false, true]) {
        test(
          '$locale, lock-screen safe $safe: says neither who answered nor what',
          () async {
            await f.trust(a, b);
            await f.shareRequest();
            await notes.setPreferences(
              a,
              locale: locale,
              lockScreenSafe: safe,
            );
            for (final outcome in StatementOutcome.values.reversed) {
              final first = outcome == StatementOutcome.declined;
              final r = first
                  ? await f.send(linkedRequest: requestId)
                  : await f.edit(
                      (await f.author.listOwn(authorId: a)).single,
                      linkedRequest: requestId,
                    );
              await notes.decide(r, outcome: outcome);
            }
            final alerts = await notes.alerts();
            expect(alerts, hasLength(2));
            await notes.deliver(due);
            await notes.deliver(due.add(const Duration(minutes: 5)));
            final pushes = f.devices.sentTo(a);
            expect(pushes, hasLength(2));
            for (final push in pushes) {
              expect(push.title, isNotEmpty);
              expect(
                push.body,
                matches(
                  locale == 'ru' ? RegExp('[А-Яа-яЁё]') : RegExp('[A-Za-z]'),
                ),
              );
            }
            for (final text in [
              for (final alert in alerts) alert.payload,
              for (final push in pushes) ...[
                jsonEncode(
                  buildFcmMessagePayload(
                    fcmToken: 'device-$a',
                    message: push,
                  ),
                ),
                '${push.entityLabel} ${push.eventSentence}',
              ],
            ]) {
              _expectSecret(text, [
                ..._content,
                b,
                'approv',
                'declin',
                'одобр',
                'отклон',
              ]);
            }
          },
        );
      }
    }

    test('never becomes an email, immediate or digest', () async {
      await f.trust(a, b);
      final r = await f.send();
      await notes.decide(r);
      await notes.item(r);
      final outbox = getIt<NotificationOutboxRepositoryPort>();
      Future<void> noDigest() async {
        expect(await outbox.accountsWithPendingEmail(), isNot(contains(a)));
        expect(await outbox.pendingForAccount(a), isEmpty);
      }

      await noDigest();
      await notes.deliver(due);
      expect(f.devices.sentTo(a), hasLength(1));
      await noDigest();
      expect(f.devices.emailTargets, isEmpty);
    });
  });

  group('Confidentiality', () {
    test(
      'neither the subject, a visitor nor the author’s agent is given the note',
      () async {
        for (final (left, right) in requiredPairs) {
          await f.trust(left, right);
        }
        final r = await f.send();
        // Another author's reviews wait for B and C, so that their Activity
        // has something to show when it is searched for the note.
        final waitingFor = <String, StatementReceipt>{};
        for (final other in [b, c]) {
          await f.trust(other, d);
          waitingFor[other] = await f.author.submit(
            authorId: d,
            subjectId: other,
            text: wording,
            submissionKey: 'about-$other',
          );
        }
        await notes.decide(r);
        await notes.item(r);
        for (final other in [b, c]) {
          final shown = await notes.activity(other);
          expect(
            shown.inbox.map((i) => i.reviewRevisionId),
            [waitingFor[other]!.revisionId],
          );
          expect(shown.feed.page.items, hasLength(1));
          expect(shown.feed.summary.unreadTotal, 1);
          expect(shown.summary.historySummary.unreadTotal, 1);
          for (final text in [
            '${shown.inbox}',
            '${shown.feed}',
            '${shown.summary}',
            '${shown.alerts}',
          ]) {
            _expectSecret(text, [privateNote, 'сапфиры']);
          }
          expect(
            await f.reviews.readResponse(
              viewerId: other,
              revisionId: r.revisionId,
            ),
            isNull,
          );
        }
        for (final shown in [
          ...(await f.reviews.listReviews(
            subjectId: b,
          )).where((s) => s.authorId == a),
          ...await f.reviews.listProfile(viewerId: c, subjectId: b),
          await f.reviews.readReview(subjectId: b, revisionId: r.revisionId),
          await f.reviews.readProfile(viewerId: c, revisionId: r.revisionId),
        ]) {
          expect(shown.revisionId, r.revisionId);
          expect(_publicFields(shown).values, isNot(contains(privateNote)));
        }

        // A review waiting for A shows that the agent's page does carry this
        // Activity. Receipts younger than the page's safety lag are held back.
        await f.trust(a, d);
        final waiting = await f.author.submit(
          authorId: d,
          subjectId: a,
          text: wording,
          submissionKey: 'about-author',
        );
        expect(await notes.stored(), hasLength(2));
        await f.pg.execute('''
UPDATE public.notification_outbox SET created_at = created_at - interval '1 hour'
WHERE account_id = '$a'
''');
        final page = await AgentAttentionRepository(f.primary).page(
          await _agentOf(f, a),
          null,
          50,
        );
        expect(
          page.changes.map((e) => e.targetId),
          contains(waiting.revisionId),
        );
        _expectSecret('$page', [privateNote, 'сапфиры']);
      },
    );

    for (final outcome in StatementOutcome.values) {
      test(
        'a note leaves the ${outcome.name} statement and its discovery as they are without one',
        () async {
          final views = <Object>[];
          for (final note in [null, privateNote]) {
            await notes.reset();
            for (final (left, right) in requiredPairs) {
              await f.trust(left, right);
            }
            final r = await f.send();
            Future<Object?> revisions() async => (await f.pg.execute('''
SELECT jsonb_agg(jsonb_build_array(to_jsonb(r), s.current_revision_id))::text
FROM public.statement_revision r
JOIN public.attributed_statement s ON s.id = r.statement_id
''')).single.single;
            final before = await revisions();
            await notes.decide(r, outcome: outcome, note: note);
            expect(await revisions(), before);
            expect(await decisions(), ['${r.revisionId} ${outcome.name}']);
            if (note != null) await notes.item(r);
            views.add([
              for (final list in [
                await f.reviews.listReviews(subjectId: b),
                await f.reviews.listProfile(viewerId: c, subjectId: b),
              ])
                [
                  for (final shown in list)
                    {
                      ..._publicFields(shown),
                      'isReviewed': shown.revisionId == r.revisionId,
                    },
                ],
            ]);
          }
          expect(views.last, views.first);
          if (outcome == StatementOutcome.approved) {
            expect((views.last as List).last, hasLength(1));
          }
        },
      );
    }

    test(
      'no log line of its delivery, opening or report holds the note',
      () async {
        const probe = 'log capture is live';
        final logs = await f.logsOf(() async {
          Logger('response delivery').fine(probe);
          await f.trust(a, b);
          final r = await f.send();
          await notes.decide(r);
          final id = await notes.item(r);
          final now = DateTime.timestamp().add(const Duration(minutes: 5));
          f.devices.offline = true;
          await notes.deliver(now);
          expect(f.devices.sent, isEmpty);
          f.devices.offline = false;
          await notes.deliver(now.add(const Duration(hours: 1)));
          expect(f.devices.sentTo(a), hasLength(1));
          await notes.expectOpens(r, [id]);
          await notes.refusal(c, id);
          await f.reviews.reportResponse(
            reporterId: a,
            revisionId: r.revisionId,
          );
        });
        expect(logs, contains(probe));
        _expectSecret(logs, [privateNote, 'сапфиры']);
      },
    );
  });

  group('Reports and erasure', () {
    Future<(int, int)> reports() async {
      final row = (await f.pg.execute('''
SELECT (SELECT count(*)::int FROM public.statement_report_copy),
       (SELECT count(*)::int FROM public.complaint)
''')).single;
      return (row[0]! as int, row[1]! as int);
    }

    test(
      'only the author, while the note is visible, can report it, and once',
      () async {
        for (final (left, right) in requiredPairs) {
          await f.trust(left, right);
        }
        final r = await f.send();
        await notes.decide(r);
        final id = await notes.item(r);
        final revisionId = (await notes.open(a, id)).revisionId;
        Future<void> report(String reporter) => f.reviews.reportResponse(
          reporterId: reporter,
          revisionId: revisionId,
        );
        Future<void> refused(String reporter) => expectLater(
          report(reporter),
          throwsA(isA<ExceptionBase>()),
        );

        await refused(b);
        await refused(c);
        for (final loss in _Loss.values) {
          await lose(loss);
          await refused(a);
          await regain(loss);
        }
        expect(await reports(), (0, 0));
        await report(a);
        await report(a);
        expect(await reports(), (1, 1));
        final copy = await f.pg.execute(
          'SELECT revision_id, kind, body FROM public.statement_report_copy',
        );
        expect(copy.single, [r.revisionId, 'response', privateNote]);
        expect(await notes.item(r), id);
      },
    );

    for (final (role, person) in [('author', a), ('subject', b)]) {
      test('deleting the $role erases the response and its alert', () async {
        await f.trust(a, b);
        final r = await f.send();
        await notes.decide(r);
        await notes.item(r);
        expect(await notes.unsentAlerts(), 1);
        expect(
          await getIt<AccountErasureCase>().deleteById(id: person),
          isTrue,
        );
        expect(await notes.storedNotes(), 0);
        expect(await notes.stored(), isEmpty);
        await notes.expectNothingUnread();
        if (person != a) await f.empty(a);
        await notes.deliver(
          DateTime.timestamp().add(const Duration(minutes: 5)),
        );
        expect(f.devices.pushTargets, isEmpty);
        expect(await notes.unsentAlerts(), 0);
      });
    }

    test(
      'the cleanup job removes the note, item, count and unsent alert at ninety days',
      () async {
        await f.trust(a, b);
        final r = await f.send();
        await notes.decide(r);
        final id = await notes.item(r);
        final end = await notes.retentionEnd();
        // The same worker also sends alerts. Keep this one unsent.
        f.devices.offline = true;
        await notes.workerPass(end.subtract(_tick));
        expect(await notes.storedNotes(), 1);
        expect(await notes.stored(), [id]);
        expect(await notes.unsentAlerts(), 1);
        await withClock(
          Clock.fixed(end.subtract(_tick)),
          () async => expect(await notes.item(r), id),
        );
        await notes.workerPass(end);
        expect(await notes.storedNotes(), 0);
        expect(await notes.stored(), isEmpty);
        await withClock(Clock.fixed(end), notes.expectNothingUnread);
        f.devices.offline = false;
        final later = end.add(const Duration(hours: 1));
        await notes.deliver(later);
        expect(f.devices.pushTargets, isEmpty);
        expect(await notes.unsentAlerts(), 0);
        await withClock(Clock.fixed(later), () => f.empty(a));
      },
    );
  });
}

const _content = [
  privateNote,
  'сапфиры',
  wording,
  editedWording,
  'azurite',
  'obsidian',
  authorName,
  responderName,
  requestTitle,
  'Malachite',
];

void _expectSecret(String text, Iterable<String> secrets) {
  for (final secret in secrets) {
    expect(text.toLowerCase(), isNot(contains(secret.toLowerCase())));
  }
}

/// Everything a reader is shown, apart from generated IDs and times.
Map<String, Object?> _publicFields(VisibleStatementRevision shown) => {
  'authorId': shown.authorId,
  'subjectId': shown.subjectId,
  'number': shown.revisionNumber,
  'text': shown.text,
  'decision': shown.decision,
  'requestId': shown.requestId,
  'requestTitle': shown.requestTitle,
};

/// An agent that [account] has connected.
Future<AgentPrincipal> _agentOf(
  ReviewDeliveryFixture f,
  String account,
) async {
  const client = 'https://agent.example.test/reader';
  await f.pg.execute('''
INSERT INTO public.agent_client (id, kind, verified)
VALUES ('$client', 'cimd', true) ON CONFLICT (id) DO NOTHING
''');
  final grant = await f.pg.execute('''
INSERT INTO public.agent_grant
  (user_id, client_id, resource, scopes, policy, label, terms_version)
SELECT '$account', '$client', uri, ARRAY['tentura.read'], '{}'::jsonb,
       'Reader', '2026-12'
FROM public.oauth_resource WHERE uri LIKE '%/mcp'
RETURNING id::text
''');
  return (
    userId: account,
    grantId: grant.single.single! as String,
    familyId: null,
    clientId: client,
    effectiveScopes: const ['tentura.read'],
    policy: (
      confirmMode: AgentConfirmMode.negativeOnly,
      admissionMode: AgentAdmissionMode.any,
      dailyOutwardBudget: null,
    ),
  );
}
