import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/port/friend_context_repository_port.dart';

@Injectable(
  as: FriendContextRepositoryPort,
  env: [Environment.test],
  order: 1,
)
class FriendContextRepositoryMock implements FriendContextRepositoryPort {
  @override
  Future<List<FriendContextRow>> fetchFriendContextsBatch({
    required String viewerId,
    required List<String> friendIds,
  }) => Future.value(const []);
}
