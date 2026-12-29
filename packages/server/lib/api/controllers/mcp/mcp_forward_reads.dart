part of 'mcp_people_reads.dart';

const _staleCursor = McpPrivateWriteRefusal({'code': 'stale_cursor'});
const _nullableId = {
  'type': ['string', 'null'],
};
const _nullableEnvelope = {
  'type': ['object', 'null'],
};
const _forwardNodeSchema = {
  'type': 'object',
  'properties': {
    'userId': _nullableId,
    'displayName': _nullableEnvelope,
    'anonymousCount': {'type': 'integer'},
  },
};
const _deliveryFields = {
  'createdAt': {'type': 'string', 'format': 'date-time'},
  'note': _nullableEnvelope,
};
const _treeFields = {
  ..._deliveryFields,
  'id': {'type': 'string'},
  'parentEdgeId': _nullableId,
  'sender': _forwardNodeSchema,
  'recipient': _forwardNodeSchema,
  'forwardedOn': {'type': 'boolean'},
  'offerStatus': {'type': 'string'},
  'deadEnd': {'type': 'boolean'},
  'readAt': {
    'type': ['string', 'null'],
    'format': 'date-time',
  },
  'declinedInvite': {
    'type': ['boolean', 'null'],
  },
};

_Json _forwardNode(HelpPathNode node) => {
  'userId': node.userId,
  'displayName': node.displayName,
  'anonymousCount': node.anonymousCount,
};

const _pendingFields = {
  'id': {'type': 'string'},
  'phantomId': {'type': 'string'},
  'displayName': _untrustedText,
  'state': {'type': 'string'},
  'mergeId': _nullableId,
  'isAccount': {'type': 'boolean'},
};

extension _ForwardReads on McpPeopleReads {
  Map<String, McpPrincipalTool> get _forwardReads => {
    'tentura_request_pending_forwards': _readTool(
      'List my pending Request deliveries and linked account offers',
      (agent, args) async {
        final id = _requestId(args);
        final page = _pageRequest(agent, args, 'mcp-pending-forwards:$id');
        final rows = await _phantoms.pendingForRequest(
          viewerId: agent.user.id,
          beaconId: id,
        );
        final (:items, :nextCursor) = _anchoredPage(
          page,
          rows,
          (row) => row.id,
          stale: _staleCursor,
        );
        return {
          'items': [
            for (final row in items)
              {
                'id': row.id,
                'phantomId': row.phantomId,
                'displayName': row.displayName,
                'state': row.state.name,
                'mergeId': row.mergeId,
                'isAccount': row.isAccount,
              },
          ],
          'nextCursor': nextCursor,
        };
      },
      properties: const {
        'request_id': {'type': 'string'},
        ...McpPeopleReads._pageProperties,
      },
      requiredFields: const ['request_id'],
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: _participantPage(_pendingFields),
    ),
    'tentura_request_forward_tree': _participantTool(
      'Read visible Request forwards or the route to an active helper',
      _tree,
      optionalProperties: const {
        'helper_id': {'type': 'string'},
      },
      itemFields: _treeFields,
      output: {
        ..._participantPage(_treeFields),
        'path': {
          'type': ['array', 'null'],
          'items': _forwardNodeSchema,
        },
      },
    ),
    'tentura_request_inbound_forwards': _participantTool(
      'List my live inbound Request sources, newest first',
      _sources,
      itemFields: const {
        ..._deliveryFields,
        'edgeId': {'type': 'string'},
        'senderId': _nullableId,
        'senderName': _nullableEnvelope,
        'isSuggestedSource': {'type': 'boolean'},
      },
    ),
  };

  Future<_Json> _tree(
    String viewer,
    String id,
    _Json args,
    _PageRequest page,
  ) async {
    final helper = _stringArgument(args, 'helper_id');
    if (helper != null) {
      if (page.after != null) throw const FormatException('Unexpected cursor');
      final route = await _forwardPath.asMap(
        beaconId: id,
        currentUserId: viewer,
        helpOffererId: helper,
      );
      return {
        'items': [],
        'nextCursor': null,
        'path': route.path.map(_forwardNode).toList(),
      };
    }

    final graph = await _forwardGraph.asMap(
      beaconId: id,
      currentUserId: viewer,
    );
    final edges = graph.edges.whereType<ForwardTreeEdgeResult>().toList();
    // Derive both directions from the visible graph, not the underlying tree
    // (which includes private branches) or the current page alone.
    final visible = edges.map((e) => e.id).toSet();
    final parents = edges.map((e) => e.parentEdgeId).toSet();
    final (:items, :nextCursor) = _anchoredPage(
      page,
      edges,
      (e) => e.id,
      stale: _staleCursor,
    );
    return {
      'path': null,
      'nextCursor': nextCursor,
      'items': [
        for (final edge in items)
          {
            'id': edge.id,
            'parentEdgeId': visible.contains(edge.parentEdgeId)
                ? edge.parentEdgeId
                : null,
            'createdAt': edge.createdAt.toUtc().toIso8601String(),
            'sender': _forwardNode(edge.sender),
            'recipient': _forwardNode(edge.recipient),
            'forwardedOn': parents.contains(edge.id),
            'offerStatus': edge.offerStatus.name,
            'deadEnd':
                !parents.contains(edge.id) &&
                edge.offerStatus != ForwardRecipientOfferStatus.offered &&
                edge.offerStatus != ForwardRecipientOfferStatus.accepted,
            'readAt': edge.readAt?.toUtc().toIso8601String(),
            'declinedInvite': edge.declinedInvite,
            'note': _deliveryNote(
              edge.note,
              edge.sender.userId,
              edge.sender.displayName,
            ),
          },
      ],
    };
  }

  Future<_Json> _sources(
    String viewer,
    String id,
    _Json args,
    _PageRequest page,
  ) async {
    final (:inbound, :suggestedId) = await _inbound.listSources(
      beaconId: id,
      viewerId: viewer,
    );
    final (:items, :nextCursor) = _anchoredPage(
      page,
      inbound,
      (e) => e.id,
      stale: _staleCursor,
    );
    final senders = items.map((e) => e.senderId).toSet();
    final hidden = await _blocks.hiddenPeerIds(
      viewerId: viewer,
      peerIds: senders,
    );
    final visible = await _profileLookup.userEntitiesByIds(
      senders.difference(hidden),
    );
    return {
      'nextCursor': nextCursor,
      'items': [
        for (final edge in items)
          {
            'edgeId': edge.id,
            'createdAt': edge.createdAt.toUtc().toIso8601String(),
            'isSuggestedSource': edge.id == suggestedId,
            if (visible[edge.senderId] case final sender?) ...{
              'senderId': sender.id,
              'senderName': sender.displayName,
              'note': _deliveryNote(edge.note, sender.id, sender.displayName),
            } else ...{
              'senderId': null,
              'senderName': null,
              'note': null,
            },
          },
      ],
    };
  }
}

_Json? _deliveryNote(String? note, String? sender, String? name) =>
    note == null || note.isEmpty ? null : _authored(note, sender, name);
