import 'package:force_directed_graphview/force_directed_graphview.dart';

import '../../domain/entity/edge_details.dart';
import '../../domain/entity/node_details.dart';

/// Prefixes for injective [GraphNodeId] encoding at the Tentura UI boundary.
abstract final class TenturaGraphNodeKind {
  static const user = 'u';
  static const beacon = 'b';
  static const fieldPerson = 'fp';
  static const fieldRequest = 'fr';
  static const genealogyUser = 'gu';
  static const genealogyDeleted = 'gd';
}

/// Stable scene node id: kind + domain layout key (not render payload identity).
GraphNodeId tenturaGraphNodeId(NodeDetails node) => node.graphNodeId;

/// Domain layout id used by radial/DAG/constellation pure layout helpers.
///
/// Private markers share the layout with people and items. Keep their
/// namespace so their raw ids cannot collide with another kind.
String tenturaLayoutDomainId(GraphNodeId graphNodeId) {
  if (graphNodeId.startsWith(FieldPhantomNode.graphPrefix)) {
    return graphNodeId;
  }
  final separator = graphNodeId.indexOf(':');
  if (separator <= 0 || separator >= graphNodeId.length - 1) {
    throw ArgumentError.value(
      graphNodeId,
      'graphNodeId',
      'expected kind:domainKey encoding',
    );
  }
  return graphNodeId.substring(separator + 1);
}

/// The Field layout uses raw person ids for its trust tree. Preserve the
/// beacon namespace when a satellite would otherwise overwrite a person.
String fieldBeaconLayoutId(String id, String egoId, Set<String> peerIds) =>
    id == egoId || peerIds.contains(id)
    ? '${TenturaGraphNodeKind.fieldRequest}:$id'
    : id;

/// Directed trust/forwards/genealogy edge identity (style-independent).
GraphEdgeId tenturaGraphEdgeId(EdgeDetails edge) {
  final sourceId = tenturaGraphNodeId(edge.source);
  final destinationId = tenturaGraphNodeId(edge.destination);
  return 'd:$sourceId->$destinationId';
}

/// Builds a bijection from layout domain id to graph node id for one request.
Map<String, GraphNodeId> tenturaGraphIdsByDomainId(
  Iterable<GraphNodeId> graphNodeIds, {
  String Function(String)? beaconLayoutId,
}) {
  final byDomain = <String, GraphNodeId>{};
  for (final graphId in graphNodeIds) {
    final raw = tenturaLayoutDomainId(graphId);
    final domainId =
        beaconLayoutId != null &&
            graphId.startsWith('${TenturaGraphNodeKind.fieldRequest}:')
        ? beaconLayoutId(raw)
        : raw;
    final existing = byDomain[domainId];
    if (existing != null && existing != graphId) {
      throw ArgumentError(
        'duplicate layout domain id $domainId for graph ids $existing and $graphId',
      );
    }
    byDomain[domainId] = graphId;
  }
  return byDomain;
}

GraphController<NodeDetails, EdgeDetails> createTenturaGraphController() =>
    GraphController(
      nodeIdOf: tenturaGraphNodeId,
      edgeIdOf: tenturaGraphEdgeId,
      nodeSizeOf: (node) => node.size,
      nodeSimulationFixedOf: (node) => node.pinned,
      edgeSourceOf: (edge) => edge.source,
      edgeDestinationOf: (edge) => edge.destination,
    );
