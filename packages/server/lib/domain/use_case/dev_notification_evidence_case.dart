import '../entity/notification_outbox_item_entity.dart';
import '../notification/notification_copy_renderer.dart';
import '../notification/notification_identity.dart';
import '../port/notification_preference_repository_port.dart';

typedef DevRenderedNotice = ({
  String id,
  String kind,
  String presentationKey,
  DateTime createdAt,
  String title,
  String body,
});

/// Renders the selected puppet's receipts without handing off any channels.
final class DevNotificationEvidenceCase {
  const DevNotificationEvidenceCase(
    this._outbox,
    this._preferences,
    this._identity,
  );

  final Future<List<NotificationOutboxItemEntity>> Function(String) _outbox;
  final NotificationPreferenceRepositoryPort _preferences;
  final NotificationIdentityPort _identity;

  static const _renderer = NotificationCopyRenderer();

  Future<List<DevRenderedNotice>> read(String accountId) async {
    final rows = await _outbox(accountId);
    if (rows.isEmpty) return const [];
    final preferences = await _preferences.getForAccount(accountId);
    final requests = [
      for (final row in rows)
        IdentityRequest(
          beaconId: row.beaconId ?? '',
          actorId: row.actorUserId,
          relatedBeaconId: switch (row.presentationPayload['relatedBeaconId']) {
            final String id => id,
            _ => null,
          },
        ),
    ];
    final coTakers = <int, int>{};
    for (final (index, row) in rows.indexed) {
      if ((row.presentationKey, row.presentationPayload['withUserId']) case (
        'baton_taken',
        final String id,
      ) when id.isNotEmpty) {
        coTakers[index] = requests.length;
        requests.add(
          IdentityRequest(beaconId: row.beaconId ?? '', actorId: id),
        );
      }
    }
    final identities = await _identity.resolve(accountId, requests);
    final now = DateTime.timestamp();
    return [
      for (final (index, row) in rows.indexed)
        _render(
          row,
          identities[index],
          switch (coTakers[index]) {
            final int i => identities[i],
            null => null,
          },
          locale: preferences.locale,
          tzOffsetMinutes: preferences.tzOffsetMinutes,
          now: now,
        ),
    ];
  }

  static DevRenderedNotice _render(
    NotificationOutboxItemEntity row,
    NotificationIdentity identity,
    NotificationIdentity? coTaker, {
    required String locale,
    required int tzOffsetMinutes,
    required DateTime now,
  }) {
    final key = row.presentationKey ?? '';
    final ({String title, String body}) copy;
    if (identity.hidesNotification ||
        !NotificationCopyRenderer.isRenderableKey(key)) {
      // A receipt with a legacy key has no renderable facts. Do not expose
      // stored copy (or links) as a fallback.
      copy = _renderer.lockScreenSafe(row.category, locale);
    } else {
      final rendered = _renderer.render(
        presentationKey: key,
        kind: row.kind,
        facts: NotificationCopyRenderer.mergeCoTakerFacts(
          row.presentationPayload,
          coTaker,
        ),
        identity: identity,
        locale: locale,
        tzOffsetMinutes: tzOffsetMinutes,
        now: now,
      );
      copy = (title: rendered.headline, body: rendered.sentence);
    }
    return (
      id: row.id,
      kind: row.kind.name,
      presentationKey: key,
      createdAt: row.createdAt,
      title: copy.title,
      body: copy.body,
    );
  }
}
