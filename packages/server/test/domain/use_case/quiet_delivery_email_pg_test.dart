@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/quiet_delivery_mail.dart';
import '../../support/quiet_delivery_probe.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

const _kinds = {'Request': kindRequest, 'Post': kindPost};

const _quietName = 'Quentin Hush';
const _usualName = 'Nora Plain';
const _quietNote = 'the hushed words';
const _usualNote = 'Read this before Saturday';

/// No email says anything about a quiet forward or is sent because of one,
/// and every other email goes out as if the quiet forward had never happened.
/// The real worker, digest and immediate email run over what the production
/// GraphQL endpoint stored; only the transport is replaced.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_DELIVERY_EMAIL_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_mail',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietDeliveryMail mail;
  late QuietForwardsHarness app;
  late QuietDeliveries forwards;
  NotificationOutboxRepositoryPort outbox() =>
      getIt<NotificationOutboxRepositoryPort>();

  setUpAll(() async {
    mail = QuietDeliveryMail.install();
    app = await QuietForwardsHarness.start(target);
    forwards = QuietDeliveries(app);
  });
  setUp(() async {
    await app.reset();
    mail.clear();
    for (final (id, name) in [
      (quietSender, _quietName),
      (quietSecondSender, _usualName),
    ]) {
      await app.db.execute(
        "UPDATE public.\"user\" SET display_name = '$name' WHERE id = '$id'",
      );
    }
    await QuietDeliveryMail.verify(app.db, quietViewer);
  });
  tearDownAll(() => app.stop());

  /// [quietSender] is kept quiet and forwards [item] with a note.
  Future<DeliveredEdge> quietly(String item, {String note = _quietNote}) =>
      forwards.deliver(item, note: note);

  Future<DeliveredEdge> asUsual(String item, {String note = _usualNote}) =>
      forwards.deliver(item, sender: quietSecondSender, note: note);

  Future<List<String>> pending() async => [
    for (final receipt in await outbox().pendingForAccount(quietViewer))
      receipt.id,
  ];

  Future<Object?> emailedAt(String receipt) async => (await app.db.execute(
    "SELECT emailed_at FROM public.notification_outbox WHERE id = '$receipt'",
  )).single.single;

  void expectNothingQuiet() {
    expect(mail.everything, isNot(contains(_quietName)));
    expect(mail.everything, isNot(contains(_quietNote)));
  }

  /// [receipts] are visible to no email path and have left no trace in the
  /// account's email history.
  Future<void> expectOutsideEmail(List<StoredReceipt> receipts) async {
    expect(
      await outbox().accountsWithPendingEmail(),
      isNot(contains(quietViewer)),
    );
    expect(await pending(), isEmpty);
    for (final receipt in receipts) {
      final key =
          (await app.db.execute(
                'SELECT dedup_key FROM public.notification_outbox '
                "WHERE id = '${receipt.id}'",
              )).single.single!
              as String;
      expect(
        await outbox().pendingForChannelCollapseKey(
          accountId: quietViewer,
          channelCollapseKey: key,
        ),
        isEmpty,
      );
      expect(await emailedAt(receipt.id), isNull);
    }
    expect(await outbox().lastEmailedAt(quietViewer), isNull);
    for (final category in NotificationCategory.values) {
      expect(
        await outbox().countRecentEmailsByCategory(
          accountId: quietViewer,
          category: category,
          window: const Duration(days: 30),
        ),
        0,
        reason: category.name,
      );
    }
  }

  test('an account with quiet forwards only is due for no email, and the '
      'next usual forward is emailed on time', () async {
    final senders = [quietSender, quietSecondSender];
    for (final sender in senders) {
      await forwards.quietManually(sender);
    }
    final cancelled = <(String, String)>[];
    for (final kind in _kinds.values) {
      final item = await forwards.item(kind: kind);
      for (final sender in senders) {
        final edge = await forwards.deliver(
          item,
          sender: sender,
          note: _quietNote,
        );
        cancelled.add((edge.id, sender));
      }
    }
    final receipts = await forwards.receipts(quietViewer);
    expect(receipts, hasLength(4));

    await expectOutsideEmail(receipts);
    await mail.runWorker();
    await mail.runDigest();
    expect(mail.immediate, isEmpty);
    expect(mail.digests, isEmpty);
    await expectOutsideEmail(receipts);

    // Neither a later change of the setting nor the end of the forward makes
    // an old quiet delivery news.
    await app.quiet.showAsUsual(quietViewer, quietSecondSender);
    for (final (edge, sender) in cancelled.take(2)) {
      expect(await forwards.cancel(edge, sender: sender), isTrue);
    }
    await mail.runWorker();
    await mail.runDigest();
    expect(mail.immediate, isEmpty);
    expect(mail.digests, isEmpty);
    await expectOutsideEmail(receipts);

    final post = await forwards.item(kind: kindPost);
    await asUsual(post);
    await mail.runWorker();
    expect(
      mail.immediate.single.rendered.text,
      allOf(contains(_usualName), contains(_usualNote)),
      reason: 'no cooldown was started by the quiet ones',
    );
    final request = await forwards.item();
    await asUsual(request);
    await mail.runWorker();
    await mail.runDigest();
    expect(mail.digests.single.items, 1);
    expect(mail.digests.single.rendered.text, contains(_usualName));
    expectNothingQuiet();
  });

  for (final MapEntry(key: name, value: kind) in _kinds.entries) {
    for (final quietFirst in [true, false]) {
      test('the digest about a $name forwarded '
          '${quietFirst ? 'quietly and then as usual' : 'as usual and then '
                    'quietly'} tells of the usual forward only', () async {
        final item = await forwards.item(kind: kind);
        await forwards.quietManually();
        if (quietFirst) await quietly(item);
        await asUsual(item);
        if (!quietFirst) await quietly(item);
        final usual = await forwards.forwardReceipt(
          item,
          actor: quietSecondSender,
        );
        final quiet = await forwards.forwardReceipt(item);

        expect(
          await outbox().accountsWithPendingEmail(),
          contains(quietViewer),
        );
        expect(await pending(), [usual.id]);
        await mail.runDigest();

        final digest = mail.digests.single;
        expect(digest.to, QuietDeliveryMail.addressOf(quietViewer));
        expect(digest.items, 1);
        expect(
          digest.rendered.text,
          allOf(contains(_usualName), contains(_usualNote)),
        );
        expectNothingQuiet();
        expect(await emailedAt(usual.id), isNotNull);
        expect(await emailedAt(quiet.id), isNull);

        await mail.runDigest(days: 5);
        expect(mail.digests, hasLength(1), reason: 'nothing is left to say');
      });
    }
  }

  for (final quietFirst in [true, false]) {
    test('a Post shared ${quietFirst ? 'quietly and then as usual' : 'as '
                  'usual and then quietly'} is emailed at once with the usual '
        'share only', () async {
      final item = await forwards.item(kind: kindPost);
      await forwards.quietManually();
      if (quietFirst) await quietly(item);
      await asUsual(item);
      if (!quietFirst) await quietly(item);
      final keys = await app.db.execute(
        'SELECT DISTINCT dedup_key FROM public.notification_outbox '
        "WHERE account_id = '$quietViewer'",
      );
      expect(keys, hasLength(1), reason: 'both shares have one collapse key');

      await mail.runWorker();

      final email = mail.immediate.single;
      expect(email.to, QuietDeliveryMail.addressOf(quietViewer));
      for (final part in [email.rendered.text, email.rendered.html]) {
        expect(part, allOf(contains(_usualName), contains(_usualNote)));
      }
      final quiet = await forwards.forwardReceipt(item);
      final usual = await forwards.forwardReceipt(
        item,
        actor: quietSecondSender,
      );
      expect(await emailedAt(usual.id), isNotNull);
      expect(await emailedAt(quiet.id), isNull);
      await mail.runDigest();
      expect(mail.digests, isEmpty, reason: 'the usual share was emailed');
      expectNothingQuiet();
    });
  }

  test('the note of a quiet share is not emailed with the noteless share the '
      'same person made before it', () async {
    final item = await forwards.item(kind: kindPost);
    final first = await forwards.deliver(item);
    expect(first.quiet, isFalse);
    expect(await forwards.cancel(first.id, sender: quietSender), isTrue);
    await forwards.quietManually();
    await quietly(item);

    await mail.runWorker();
    expect(mail.immediate, isEmpty, reason: 'the usual share had no note');
    await mail.runDigest();

    expect(mail.digests.single.items, 1, reason: 'the usual share');
    expect(mail.everything, isNot(contains(_quietNote)));
  });

  test('a usual share is emailed with its own note after a quiet one by the '
      'same person was cancelled', () async {
    final item = await forwards.item(kind: kindPost);
    await forwards.quietManually();
    final first = await quietly(item);
    final quiet = await forwards.forwardReceipt(item);
    expect(await forwards.cancel(first.id, sender: quietSender), isTrue);
    await app.quiet.showAsUsual(quietViewer, quietSender);
    await forwards.deliver(item, note: _usualNote);

    await mail.runWorker();

    expect(
      mail.immediate.single.rendered.text,
      allOf(contains(_quietName), contains(_usualNote)),
    );
    expect(mail.everything, isNot(contains(_quietNote)));
    await mail.runDigest();
    expect(mail.digests, isEmpty, reason: 'the quiet share stays quiet');
    expect(await emailedAt(quiet.id), isNull);
  });

  test('the note of a quiet share sends no email at once for a noteless share '
      'by somebody else', () async {
    final item = await forwards.item(kind: kindPost);
    await forwards.quietManually();
    await asUsual(item, note: '');
    await quietly(item);

    await mail.runWorker();
    expect(mail.immediate, isEmpty);
    await mail.runDigest();

    final digest = mail.digests.single;
    expect(digest.items, 1);
    expect(digest.rendered.text, contains(_usualName));
    expectNothingQuiet();
  });

  test('a usual forward is still emailed when its sender is quieted before '
      'the email goes out', () async {
    final before = await forwards.item(kind: kindPost);
    final after = await forwards.item(kind: kindPost);
    await forwards.deliver(before, note: _usualNote);
    await forwards.quietManually();
    await quietly(after);

    await mail.runWorker();

    expect(
      mail.immediate.single.rendered.text,
      allOf(contains(_quietName), contains(_usualNote)),
    );
    await mail.runDigest();
    expect(mail.digests, isEmpty, reason: 'only the quiet one is left');
    expect(mail.everything, isNot(contains(_quietNote)));
  });

  test('a status change told to a mere watcher without push is still picked '
      'for email, though the same Request was forwarded quietly', () async {
    final item = await forwards.item();
    await forwards.quietManually();
    await quietly(item);
    // 1: the viewer only watches the Request.
    await app.db.execute(
      'UPDATE public.inbox_item SET status = 1 '
      "WHERE user_id = '$quietViewer' AND beacon_id = '$item'",
    );
    await app.app.data(
      quietAuthor,
      r'mutation($b: String!) { beaconCancel(id: $b) { __typename } }',
      {'b': item},
    );
    final change = (await forwards.receipts(quietViewer)).singleWhere(
      (receipt) => receipt.event != 'relayReceived',
    );
    expect(change.event, 'requestStatusChanged');
    expect(change.channelEligible, isFalse);

    expect(
      await outbox().accountsWithPendingEmail(),
      contains(quietViewer),
    );
    expect(await pending(), [change.id]);
    await mail.runDigest();
    expect(mail.digests.single.items, 1);
    expectNothingQuiet();
  });
}
