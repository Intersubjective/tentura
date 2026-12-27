import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/quiet_forwards.dart';
import 'package:tentura_server/domain/port/quiet_forwards_port.dart';

import '_use_case_base.dart';

/// Whose forwards the viewer gets quietly. It is their private matter: nobody
/// else is told, and it is no trust evidence.
@Singleton(order: 2)
final class QuietForwardsCase extends UseCaseBase {
  QuietForwardsCase(
    this._quiets, {
    required super.env,
    required super.logger,
  });

  static const _expiryBatch = 100;

  final QuietForwardsPort _quiets;

  Future<QuietForwards> state({required String userId}) => _quiets.of(userId);

  Future<ActiveQuiet?> acceptOffer({
    required String userId,
    required String offerId,
  }) => _quiets.acceptOffer(viewerId: userId, offerId: offerId);

  Future<bool> declineOffer({
    required String userId,
    required String offerId,
  }) => _quiets.declineOffer(viewerId: userId, offerId: offerId);

  Future<String?> quietSender({
    required String userId,
    required String senderId,
  }) => _quiets.quietSender(viewerId: userId, senderId: senderId);

  Future<bool> undoQuietSender({
    required String userId,
    required String changeId,
  }) => _quiets.undoQuietSender(viewerId: userId, changeId: changeId);

  Future<void> showAsUsual({
    required String userId,
    required String senderId,
  }) => _quiets.showAsUsual(viewerId: userId, senderId: senderId);

  /// Ends every quiet whose time is over. Run by the task worker.
  Future<void> expireDue() async {
    while (await _quiets.expireDue(limit: _expiryBatch) == _expiryBatch) {}
  }
}
