import 'package:gql/ast.dart';
import 'package:gql/language.dart';

const approvedOnWire = '2026-11-12T10:00:00Z';
const consumedOnWire = '2026-11-12T11:00:00Z';
const revokedOnWire = '2026-11-12T12:00:00Z';

Map<String, dynamic> graphEdgeOnWire({
  required String id,
  required String beaconId,
  required String authorId,
  required String recipientId,
  String? preapprovedAt,
  String? preapprovalConsumedAt,
  String? preapprovalRevokedAt,
  bool? recipientPreapproved,
}) => {
  '__typename': 'v2_ForwardGraphEdge',
  'id': id,
  'beaconId': beaconId,
  'senderId': authorId,
  'recipientId': recipientId,
  'parentEdgeId': null,
  'batchId': 'batch-1',
  'createdAt': approvedOnWire,
  'readAt': null,
  'declinedInvite': false,
  'forwardedOn': false,
  'offerStatus': 'none',
  'sender': null,
  'recipient': null,
  'preapprovedAt': preapprovedAt,
  'preapprovalConsumedAt': preapprovalConsumedAt,
  'preapprovalRevokedAt': preapprovalRevokedAt,
  'recipientPreapproved': recipientPreapproved,
};

Map<String, dynamic> graphOnWire({
  required String beaconId,
  required String authorId,
  required String viewerId,
  required List<Map<String, dynamic>> edges,
}) => {
  'beaconForwardGraph': {
    '__typename': 'v2_ForwardGraphResult',
    'beaconId': beaconId,
    'authorId': authorId,
    'viewerId': viewerId,
    'helpOffererIds': <String>[],
    'edges': edges,
  },
};

/// Behave like GraphQL: an unselected timestamp cannot reach the mapper.
Map<String, dynamic> selectGraphEdgeFields(
  String query,
  Map<String, dynamic> data,
) {
  final document = parseString(query);
  final fragments = {
    for (final fragment
        in document.definitions.whereType<FragmentDefinitionNode>())
      fragment.name.value: fragment.selectionSet,
  };
  Iterable<FieldNode> fields(SelectionSetNode set) sync* {
    for (final selection in set.selections) {
      switch (selection) {
        case FieldNode():
          yield selection;
        case InlineFragmentNode():
          yield* fields(selection.selectionSet);
        case FragmentSpreadNode():
          yield* fields(fragments[selection.name.value]!);
      }
    }
  }

  Object? select(Object? value, SelectionSetNode? set) {
    if (set == null || value == null) return value;
    if (value is List<Object?>) {
      return [for (final item in value) select(item, set)];
    }
    final object = value as Map<String, dynamic>;
    return {
      for (final field in fields(set))
        (field.alias ?? field.name).value: select(
          object[field.name.value],
          field.selectionSet,
        ),
    };
  }

  final operation = document.definitions
      .whereType<OperationDefinitionNode>()
      .single;
  return select(data, operation.selectionSet)! as Map<String, dynamic>;
}
