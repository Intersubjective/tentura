import 'package:drift/drift.dart';

import 'beacon_forward_edges.dart';

/// Forward edges that carry an author invitation, new or reused. Any other
/// edge is an ordinary forward. Server-only: Hasura must never track it.
class AuthorInviteEdges extends Table {
  late final forwardEdgeId = text().references(
    BeaconForwardEdges,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @override
  Set<Column<Object>> get primaryKey => {forwardEdgeId};

  @override
  String get tableName => 'author_invite_edge';
}
