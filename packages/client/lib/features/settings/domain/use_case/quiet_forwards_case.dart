import 'package:injectable/injectable.dart';

import 'package:tentura/domain/port/quiet_forwards_repository_port.dart';

@lazySingleton
final class QuietForwardsCase {
  QuietForwardsCase(this._repository);

  final QuietForwardsRepositoryPort _repository;

  /// Whether any quiet of [senderId] is active, whatever its source or kind.
  Future<bool> isQuieted({required String senderId}) async {
    final state = await _repository.fetchQuietForwards();
    return state.quiets.any((quiet) => quiet.senderId == senderId);
  }

  Future<void> quietSender({required String senderId}) =>
      _repository.quietSender(senderId: senderId);

  Future<void> showAsUsual({required String senderId}) =>
      _repository.showAsUsual(senderId: senderId);
}
