import 'package:drift/drift.dart';

import 'beacon_forward_edges.dart';

/// Forward edges the recipient themself answered with «Can't help». Without a
/// row, the same outcome says only that they left the Post, or is older than
/// m0431. Server-only: Hasura must never track it.
@DataClassName('ContactCantHelpAnswerRow')
class ContactCantHelpAnswers extends Table {
  late final forwardEdgeId = text().references(
    BeaconForwardEdges,
    #id,
    onDelete: KeyAction.cascade,
  )();

  @override
  Set<Column<Object>> get primaryKey => {forwardEdgeId};

  @override
  String get tableName => 'contact_cant_help_answer';
}
