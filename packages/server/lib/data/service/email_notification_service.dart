import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/port/email_link_port.dart';
import 'package:tentura_server/domain/entity/email_notification_content.dart';
import 'package:tentura_server/domain/entity/beacon_notification_intent.dart';
import 'package:tentura_server/domain/entity/notification_priority.dart';
import 'package:tentura_server/domain/entity/notification_outbox_item_entity.dart';
import 'package:tentura_server/domain/notification/beacon_notification_copy_builder.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/entity/notification_channel.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/notification/invite_accepted_copy.dart';
import 'package:tentura_server/domain/notification/notification_copy_renderer.dart';
import 'package:tentura_server/domain/notification/notification_preference_gate.dart';
import 'package:tentura_server/domain/port/email_notification_port.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/port/notification_preference_repository_port.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';
import 'package:tentura_server/domain/port/verified_contact_repository_port.dart';
import 'package:tentura_server/env.dart';

@LazySingleton(
  as: EmailNotificationPort,
  env: [Environment.dev, Environment.prod],
)
class EmailNotificationService implements EmailNotificationPort {
  EmailNotificationService(
    this._preferences,
    this._presence,
    this._email,
    this._contacts,
    this._outbox,
    this._links,
    this._env,
    this._logger,
  );

  final NotificationPreferenceRepositoryPort _preferences;
  final UserPresenceRepositoryPort _presence;
  final EmailSenderPort _email;
  final VerifiedContactRepositoryPort _contacts;
  final NotificationOutboxRepositoryPort _outbox;
  final EmailLinkPort _links;
  final Env _env;
  final Logger _logger;

  static const _gate = NotificationPreferenceGate();
  static const _copyBuilder = BeaconNotificationCopyBuilder();
  static const _renderer = NotificationCopyRenderer();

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
  }) async {
    if (kind == NotificationKind.inviteAccepted && copy == null) {
      await considerImmediateByCategory(
        recipientUserId: recipientUserId,
        channelCollapseKey: channelCollapseKey,
        title: title,
        body: body,
        actionUrl: actionUrl,
        categoryScope: NotificationCategory.connections.name,
      );
      return;
    }

    final shares = kind == NotificationKind.newRelay
        ? (await _outbox.pendingForChannelCollapseKey(
                accountId: recipientUserId,
                channelCollapseKey: channelCollapseKey,
              ))
              .where(
                (item) =>
                    item.category == NotificationCategory.postsSharedWithMe &&
                    item.digestPost != null,
              )
              .toList()
        : const <NotificationOutboxItemEntity>[];
    if (kind == NotificationKind.newRelay &&
        !shares.any(
          (item) => item.digestPost?.senderNote.trim().isNotEmpty ?? false,
        )) {
      return;
    }
    final category = shares.isEmpty ? categoryOf(kind) : shares.first.category;
    if (category != NotificationCategory.asksOfMe &&
        category != NotificationCategory.postsSharedWithMe) {
      return;
    }
    if (kNoImmediateEmailKinds.contains(kind)) {
      return;
    }

    final prefs = await _preferences.getForAccount(recipientUserId);
    final presence = await _presence.get(recipientUserId);
    final now = DateTime.timestamp();
    final decision = _gate.decideEmail(
      category: category,
      prefs: prefs,
      presence: presence,
      pushDelivered: pushDelivered,
      now: now,
      beaconId: beaconId.isEmpty ? null : beaconId,
    );
    if (decision != EmailDecision.immediate) {
      return;
    }

    final email = await _contacts.getPrimaryEmailForAccount(recipientUserId);
    if (email == null) {
      return;
    }

    // Per-category cooldown (anti-flood).
    final recent = await _outbox.countRecentEmailsByCategory(
      accountId: recipientUserId,
      category: category,
      window: _env.emailNotifCooldown,
    );
    if (recent > 0) {
      return;
    }

    final unsubscribeUrl = _links.unsubscribeUrl(
      accountId: recipientUserId,
      scope: category.name,
    );
    final content = EmailNotificationContent(
      item: copy != null
          ? _renderedItem(
              copy: copy,
              category: category,
              quoteLabel: shares.isEmpty,
              lockScreenSafe: prefs.lockScreenSafe,
              locale: prefs.locale,
              url: _links.absolute(actionUrl),
            )
          : shares.isNotEmpty
          ? _copyBuilder.digestPostItem(
              receipts: shares,
              locale: prefs.locale,
              url: _links.absolute(actionUrl),
            )
          : _localizedItem(
              kind: kind,
              beaconId: beaconId,
              title: title,
              body: body,
              actionUrl: actionUrl,
              locale: prefs.locale,
            ),
      unsubscribeUrl: unsubscribeUrl,
      managePrefsUrl: _links.manageUrl(),
    );

    try {
      await _email.sendNotificationEmail(
        to: email,
        locale: prefs.locale,
        content: content,
        listUnsubscribeUrl: unsubscribeUrl,
      );
      if (shares.isNotEmpty) {
        // Shares arriving during SMTP were not rendered in this email.
        await _outbox.markEmailed([for (final share in shares) share.id]);
      } else {
        await _outbox.markEmailedByChannelCollapseKey(
          accountId: recipientUserId,
          channelCollapseKey: channelCollapseKey,
        );
      }
    } on Object catch (e, s) {
      _logger.warning(
        '[Email] immediate send failed for $recipientUserId',
        e,
        s,
      );
    }
  }

  @override
  Future<bool> considerImmediateByCategory({
    required String recipientUserId,
    required String channelCollapseKey,
    required String title,
    required String body,
    required String actionUrl,
    required String categoryScope,
  }) async {
    final category = notificationCategoryFromName(categoryScope);
    if (category == null) {
      return false;
    }
    // Keep asks-of-me's conservative policy routed through `considerImmediate`.
    if (category == NotificationCategory.asksOfMe ||
        category == NotificationCategory.postsSharedWithMe) {
      return false;
    }

    final prefs = await _preferences.getForAccount(recipientUserId);
    final now = DateTime.timestamp();
    final allowed = _gate.allowsChannel(
      channel: NotificationChannel.email,
      category: category,
      prefs: prefs,
      now: now,
    );
    if (!allowed) {
      return false;
    }

    final email = await _contacts.getPrimaryEmailForAccount(recipientUserId);
    if (email == null) {
      return false;
    }

    // Per-category cooldown (anti-flood).
    final recent = await _outbox.countRecentEmailsByCategory(
      accountId: recipientUserId,
      category: category,
      window: _env.emailNotifCooldown,
    );
    if (recent > 0) {
      return false;
    }

    final connection = category == NotificationCategory.connections
        ? (await _outbox.pendingForChannelCollapseKey(
                accountId: recipientUserId,
                channelCollapseKey: channelCollapseKey,
              ))
              .where(
                (receipt) =>
                    receipt.presentationPayload['eventType'] ==
                    AttentionEventType.mutualConnectionFormed.name,
              )
              .firstOrNull
        : null;
    final isConnectionTitle =
        category == NotificationCategory.connections &&
        title == InviteAcceptedCopy.mutualConnectionTitle();
    final unsubscribeUrl = _links.unsubscribeUrl(
      accountId: recipientUserId,
      scope: category.name,
    );
    final content = EmailNotificationContent(
      item: _localizedItem(
        kind: connection == null && category == NotificationCategory.connections
            ? NotificationKind.inviteAccepted
            : null,
        title: isConnectionTitle
            ? InviteAcceptedCopy.mutualConnectionTitle(locale: prefs.locale)
            : title,
        body: connection == null
            ? body
            : InviteAcceptedCopy.mutualConnectionBody(
                actorDisplayName: connection.actorDisplayName,
                lapsedRequestTitle: switch (connection
                    .presentationPayload['lapsedRequestTitle']) {
                  final String title => title,
                  _ => null,
                },
                locale: prefs.locale,
              ),
        actionUrl: actionUrl,
        locale: prefs.locale,
      ),
      unsubscribeUrl: unsubscribeUrl,
      managePrefsUrl: _links.manageUrl(),
    );

    try {
      await _email.sendNotificationEmail(
        to: email,
        locale: prefs.locale,
        content: content,
        listUnsubscribeUrl: unsubscribeUrl,
      );
      await _outbox.markEmailedByChannelCollapseKey(
        accountId: recipientUserId,
        channelCollapseKey: channelCollapseKey,
      );
      return true;
    } on Object catch (e, s) {
      _logger.warning(
        '[Email] immediate send failed for $recipientUserId',
        e,
        s,
      );
      return false;
    }
  }

  EmailNotificationItem _renderedItem({
    required NotificationCopy copy,
    required NotificationCategory category,
    required bool quoteLabel,
    required bool lockScreenSafe,
    required String locale,
    required String url,
  }) {
    if (lockScreenSafe) {
      final safe = _renderer.lockScreenSafe(category, locale).body;
      return EmailNotificationItem(
        title: safe,
        body: safe,
        url: url,
        subject: safe,
      );
    }
    return EmailNotificationItem(
      title: copy.entityLabel ?? copy.headline,
      body: copy.sentence,
      url: url,
      subject: _renderer.emailSubject(copy, quoteLabel: quoteLabel),
      excerpt: copy.entityLabel == null ? null : copy.excerpt,
    );
  }

  EmailNotificationItem _localizedItem({
    required NotificationKind? kind,
    required String title,
    required String body,
    required String actionUrl,
    required String locale,
    String beaconId = '',
  }) {
    final copy = kind != NotificationKind.inviteAccepted
        ? BeaconNotificationCopy(title: title, body: body, actionUrl: actionUrl)
        : _copyBuilder.localizeStored(
            intent: BeaconNotificationIntent(
              kind: NotificationKind.inviteAccepted,
              priority: NotificationPriority.high,
              beaconId: beaconId,
              actorUserId: '',
            ),
            title: title,
            body: body,
            actionUrl: actionUrl,
            locale: locale,
          );
    return EmailNotificationItem(
      title: copy.title,
      body: copy.body,
      url: _links.absolute(copy.actionUrl),
    );
  }
}
