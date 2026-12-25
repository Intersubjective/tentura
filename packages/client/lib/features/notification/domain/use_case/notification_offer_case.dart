import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:synchronized/synchronized.dart';

import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

import '../entity/notification_offer_history.dart';
import '../entity/notification_permission_status.dart';
import '../port/fcm_local_repository_port.dart';

export '../entity/notification_offer_history.dart'
    show NotificationOfferTrigger;

/// Decides when to offer notifications without being asked: after a moment of
/// value, or in the third session if nothing has offered yet. Never asks the
/// system itself.
@singleton
class NotificationOfferCase {
  NotificationOfferCase(
    this._local,
    this._settings, {
    @ignoreParam DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const _snooze = Duration(days: 7);
  static const _maxOffers = 3;
  static const _fallbackSession = 3;

  final FcmLocalRepositoryPort _local;

  final SettingsRepositoryPort _settings;

  final DateTime Function() _clock;

  final _lock = Lock();

  final _moments = StreamController<NotificationOfferTrigger>.broadcast();

  /// Actions the person has just completed, see [report].
  Stream<NotificationOfferTrigger> get moments => _moments.stream;

  void report(NotificationOfferTrigger trigger) => _moments.add(trigger);

  @disposeMethod
  Future<void> dispose() => _moments.close();

  /// Whether to show the offer for [trigger] now; true records it as shown.
  Future<bool> claimOffer({
    required String accountId,
    required NotificationOfferTrigger trigger,
  }) => _lock.synchronized(() async {
    final history = await _settings.getNotificationOfferHistory(accountId);
    if (history.usedTriggers.contains(trigger) || !await _mayOffer(history)) {
      return false;
    }
    await _settings.setNotificationOfferHistory(
      accountId,
      history.copyWith(
        offers: history.offers + 1,
        usedTriggers: {...history.usedTriggers, trigger},
      ),
    );
    return true;
  });

  /// Counts a new session; true means show the offer now (recorded as shown).
  Future<bool> startSession({required String accountId}) =>
      _lock.synchronized(() async {
        final stored = await _settings.getNotificationOfferHistory(accountId);
        final history = stored.copyWith(sessions: stored.sessions + 1);
        final offer =
            history.sessions >= _fallbackSession &&
            history.offers == 0 &&
            await _mayOffer(history);
        await _settings.setNotificationOfferHistory(
          accountId,
          offer ? history.copyWith(offers: 1) : history,
        );
        return offer;
      });

  /// "Not now": no offer for the next seven days.
  Future<void> snooze({required String accountId}) =>
      _lock.synchronized(() async {
        final history = await _settings.getNotificationOfferHistory(accountId);
        await _settings.setNotificationOfferHistory(
          accountId,
          history.copyWith(snoozedAt: _clock()),
        );
      });

  Future<bool> _mayOffer(NotificationOfferHistory history) async {
    final snoozedAt = history.snoozedAt;
    return history.offers < _maxOffers &&
        (snoozedAt == null || _clock().difference(snoozedAt) >= _snooze) &&
        await _local.permissionStatus() ==
            NotificationPermissionStatus.notDetermined;
  }
}
