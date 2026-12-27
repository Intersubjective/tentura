import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/service/email/templates/email_template_renderer.dart';
import 'package:tentura_server/data/service/email_notification_service.dart';
import 'package:tentura_server/domain/entity/email_notification_content.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/notification/notification_copy_renderer.dart';
import 'package:tentura_server/domain/port/email_notification_port.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/domain/use_case/attention_channel_delivery_case.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/env.dart';

/// One email somebody was sent, as they read it.
typedef SentMail = ({String to, int items, RenderedEmail rendered});

/// The mail of the production graph: its worker, its digest and its immediate
/// email, with only the SMTP transport replaced by a list.
///
/// [QuietDeliveryMail.install] has to run before the graph is built, which keeps what is
/// registered already.
final class QuietDeliveryMail {
  QuietDeliveryMail.install() {
    getIt
      ..skipDoubleRegistration = true
      ..registerSingleton<EmailSenderPort>(_transport)
      ..registerLazySingleton<EmailNotificationPort>(
        () => _immediates = _AwaitedEmail(
          EmailNotificationService(
            getIt(),
            getIt(),
            _transport,
            getIt(),
            getIt(),
            getIt(),
            getIt<Env>(),
            Logger('QuietDeliveryMail'),
          ),
        ),
      );
  }

  final _transport = _RecordingTransport();
  _AwaitedEmail? _immediates;

  List<SentMail> get immediate => _transport.immediate;
  List<SentMail> get digests => _transport.digests;

  /// Everything sent so far, for "it says nothing about" checks.
  String get everything => [
    for (final mail in [...immediate, ...digests])
      '${mail.rendered.subject}\n${mail.rendered.text}\n${mail.rendered.html}',
  ].join('\n');

  void clear() {
    immediate.clear();
    digests.clear();
  }

  /// Gives [account] an address mail can be sent to.
  static Future<void> verify(Session db, String account) => db.execute('''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source)
VALUES ('Vquiet$account', '$account', 'email', '${addressOf(account)}', 'test')
''');

  static String addressOf(String account) =>
      '${account.toLowerCase()}@example.com';

  /// Lets the worker hand off every waiting job. It takes one per account at
  /// a time, so it runs until all of them are due.
  Future<void> runWorker() async {
    var now = DateTime.timestamp().add(const Duration(seconds: 5));
    for (var round = 0; round < 8; round++) {
      await getIt<AttentionChannelDeliveryCase>().runDue(
        workerId: 'quiet-delivery-mail',
        now: now,
      );
      await _immediates?.finish();
      now = now.add(const Duration(minutes: 5));
    }
  }

  /// Runs the digest at its hour, [days] days from now.
  Future<void> runDigest({int days = 2}) => getIt<EmailDigestCase>().runDue(
    now: DateTime.timestamp()
        .add(Duration(days: days))
        .copyWith(hour: getIt<Env>().emailDigestHour),
  );
}

final class _RecordingTransport implements EmailSenderPort {
  final immediate = <SentMail>[];
  final digests = <SentMail>[];

  @override
  Future<void> sendNotificationEmail({
    required String to,
    required String locale,
    required EmailNotificationContent content,
    String? listUnsubscribeUrl,
  }) async => immediate.add((
    to: to,
    items: 1,
    rendered: const EmailTemplateRenderer().renderNotification(
      content: content,
      locale: locale,
    ),
  ));

  @override
  Future<void> sendDigestEmail({
    required String to,
    required String locale,
    required EmailDigestContent content,
    String? listUnsubscribeUrl,
  }) async => digests.add((
    to: to,
    items: content.totalItems,
    rendered: const EmailTemplateRenderer().renderDigest(
      content: content,
      locale: locale,
    ),
  ));

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The hand-off does not wait for the email it considers; the tests do.
final class _AwaitedEmail implements EmailNotificationPort {
  _AwaitedEmail(this._service);

  final EmailNotificationService _service;
  final _running = <Future<void>>[];

  Future<void> finish() async {
    await Future.wait(_running).timeout(const Duration(seconds: 10));
    _running.clear();
  }

  @override
  Future<void> considerImmediate({
    required String recipientUserId,
    required NotificationKind kind,
    required String beaconId,
    required String channelCollapseKey,
    required String title,
    required String body,
    required String actionUrl,
    required bool pushDelivered,
    NotificationCopy? copy,
  }) {
    final running = _service.considerImmediate(
      recipientUserId: recipientUserId,
      kind: kind,
      beaconId: beaconId,
      channelCollapseKey: channelCollapseKey,
      title: title,
      body: body,
      actionUrl: actionUrl,
      pushDelivered: pushDelivered,
      copy: copy,
    );
    _running.add(running);
    return running;
  }

  @override
  Future<bool> considerImmediateByCategory({
    required String recipientUserId,
    required String channelCollapseKey,
    required String title,
    required String body,
    required String actionUrl,
    required String categoryScope,
  }) {
    final running = _service.considerImmediateByCategory(
      recipientUserId: recipientUserId,
      channelCollapseKey: channelCollapseKey,
      title: title,
      body: body,
      actionUrl: actionUrl,
      categoryScope: categoryScope,
    );
    _running.add(running);
    return running;
  }
}
