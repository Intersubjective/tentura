import 'package:injectable/injectable.dart';

import 'package:tentura/domain/port/quiet_forwards_repository_port.dart';

@lazySingleton
final class QuietForwardsCase {
  QuietForwardsCase(this._repository);

  final QuietForwardsRepositoryPort _repository;

  /// Fires when who is quiet may have changed, here or in another session.
  Stream<void> get changes => _repository.changes;

  /// Everybody with an active quiet, whatever its source or kind.
  Future<Set<String>> quietedSenderIds() async {
    final state = await _repository.fetchQuietForwards();
    return {for (final quiet in state.quiets) quiet.senderId};
  }

  Future<bool> isQuieted({required String senderId}) async =>
      (await quietedSenderIds()).contains(senderId);

  /// The change to give to [undoQuietSender]; null when the sender was already
  /// quiet by hand.
  Future<String?> quietSender({required String senderId}) =>
      _repository.quietSender(senderId: senderId);

  /// Takes back that one change. False when there was nothing to undo.
  Future<bool> undoQuietSender({required String changeId}) =>
      _repository.undoQuietSender(changeId: changeId);

  Future<void> showAsUsual({required String senderId}) =>
      _repository.showAsUsual(senderId: senderId);
}
