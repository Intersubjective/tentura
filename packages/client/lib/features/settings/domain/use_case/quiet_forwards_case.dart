import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:rxdart/rxdart.dart';

import 'package:tentura/domain/entity/quiet_forwards.dart';
import 'package:tentura/domain/port/quiet_forwards_repository_port.dart';

@lazySingleton
final class QuietForwardsCase {
  QuietForwardsCase(this._repository);

  final QuietForwardsRepositoryPort _repository;

  /// Writes made here: the hint about them from the server can be lost.
  final _writes = StreamController<void>.broadcast();

  /// Fires when who is quiet, or whom the server asks about, may have
  /// changed, here or in another session.
  Stream<void> get changes =>
      MergeStream([_repository.changes, _writes.stream]);

  @disposeMethod
  Future<void> dispose() => _writes.close();

  Future<T> _write<T>(Future<T> writing) async {
    final result = await writing;
    if (!_writes.isClosed) _writes.add(null);
    return result;
  }

  /// The people the server suggests to quiet, in the order to ask about them.
  Future<List<QuietOffer>> openOffers() async =>
      (await _repository.fetchQuietForwards()).offers;

  /// Does nothing when the offer is no longer open.
  Future<void> acceptOffer({required String offerId}) =>
      _write(_repository.acceptOffer(offerId: offerId));

  /// Does nothing when the offer is no longer open.
  Future<void> declineOffer({required String offerId}) =>
      _write(_repository.declineOffer(offerId: offerId));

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
      _write(_repository.quietSender(senderId: senderId));

  /// Takes back that one change. False when there was nothing to undo.
  Future<bool> undoQuietSender({required String changeId}) =>
      _write(_repository.undoQuietSender(changeId: changeId));

  Future<void> showAsUsual({required String senderId}) =>
      _write(_repository.showAsUsual(senderId: senderId));
}
