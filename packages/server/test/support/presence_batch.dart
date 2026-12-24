// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/user_presence_entity.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';

typedef PresenceBatchRead =
    Future<Map<String, UserPresenceEntity>> Function(
      List<String> ids,
    );

/// The public contract specifies the argument and result, not a method name.
/// Locate a matching tear-off on the server VM, then call it with static types.
PresenceBatchRead presenceBatch(Object reader) {
  final instance = vm.reflect(reader);
  for (final method in instance.type.instanceMembers.values) {
    if (method.isPrivate || !method.isRegularMethod || method.isOperator) {
      continue;
    }
    final read = instance.getField(method.simpleName).reflectee;
    if (read is PresenceBatchRead) return read;
  }
  fail(
    '${reader.runtimeType} has no public batch presence read of type $PresenceBatchRead',
  );
}

/// Record set reads separately from single-user reads and status updates.
mixin RecordingPresenceBatches implements UserPresenceBatchPort {
  final batches = <List<String>>[];
  UserPresenceEntity? stored(String id);

  // The in-memory fixtures have no Field-only grants or blocks.
  @override
  Future<Set<String>> watchablePeerIds({
    required String viewerId,
    required Set<String> requested,
    required Set<String> friendsAndParticipants,
  }) async => friendsAndParticipants;

  @override
  Future<Set<(String, String)>> hiddenWatches(
    Set<(String, String)> watches,
  ) async => const {};

  @override
  Future<Map<String, UserPresenceEntity>> getMany(List<String> userIds) async {
    batches.add([...userIds]);
    return {for (final id in userIds) id: ?stored(id)};
  }
}
