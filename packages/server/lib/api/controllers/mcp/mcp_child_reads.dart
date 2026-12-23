part of 'mcp_people_reads.dart';

const _childSummaryFields = {
  'id': {'type': 'string'},
  'title': _nullableText,
  'status': {'type': 'string'},
  'owner': {
    'type': ['object', 'null'],
    'properties': {
      'id': {'type': 'string'},
      'displayName': _untrustedText,
    },
  },
  'needs': {
    'type': 'array',
    'items': {'type': 'string'},
  },
  'admittedHelperCount': {'type': 'integer'},
};
const _nullableText = {
  'type': ['object', 'null'],
};

_Json? _ownedText(String? text, BeaconHierarchySummary child) => text == null
    ? null
    : _authored(text, child.owner?.id, child.owner?.displayName);

_Json _childSummary(BeaconHierarchySummary child) => {
  'id': child.beaconId,
  'title': _ownedText(child.title, child),
  'status': child.status.name,
  'owner': switch (child.owner) {
    null => null,
    final owner => {'id': owner.id, 'displayName': owner.displayName},
  },
  'needs': child.needs.toList(),
  'admittedHelperCount': child.admittedHelperCount,
};

extension _ChildReads on McpPeopleReads {
  static final _groups = BeaconHierarchyChildGroup.values.asNameMap();

  Map<String, McpPrincipalTool> get _childReads => {
    'tentura_request_hierarchy_capabilities': _participantTool(
      'Read whether I can list or create child Requests here',
      (viewer, id, _, _) async {
        final may = await _hierarchy.loadCapabilities(
          parentBeaconId: id,
          viewerId: viewer,
        );
        return {
          'canListChildren': may.canListChildren,
          'canCreateChild': may.canCreateChild,
          'denialCode': may.denialCode?.name,
        };
      },
      output: const {
        'canListChildren': {'type': 'boolean'},
        'canCreateChild': {'type': 'boolean'},
        'denialCode': _planNullableString,
      },
    ),
    'tentura_request_child_preview': _participantTool(
      'Preview a published child Request',
      (viewer, id, _, _) async {
        final child = await _hierarchy.loadChildPreview(
          beaconId: id,
          viewerId: viewer,
        );
        if (child == null) throw requestShareUnavailable;
        return {
          ..._childSummary(child),
          'description': _ownedText(child.description, child),
        };
      },
      output: const {..._childSummaryFields, 'description': _nullableText},
    ),
    'tentura_request_parent': _participantTool(
      'Read the parent of a Request, if I may see it',
      (viewer, id, _, _) async {
        final parent = await _hierarchy.loadParentReference(
          childBeaconId: id,
          viewerId: viewer,
        );
        return {
          'state': parent.state.name,
          'id': parent.beaconId,
          'title': switch (parent.title) {
            null => null,
            final title => _authored(title, null, null),
          },
          'isPost': parent.isPost,
        };
      },
      output: {
        'state': {
          'enum': [
            for (final state in BeaconParentReferenceState.values) state.name,
          ],
        },
        'id': _planNullableString,
        'title': _nullableText,
        'isPost': const {'type': 'boolean'},
      },
    ),
    'tentura_request_descendants': _participantTool(
      'List direct child Requests, newest first; pass a child’s ID to go deeper',
      (viewer, id, args, page) async {
        final group = _groups[args['group'] ?? 'active'];
        if (group == null) throw const FormatException('Invalid group');
        final BeaconHierarchyPage children;
        try {
          children = await _hierarchy.listChildren(
            parentBeaconId: id,
            viewerId: viewer,
            group: group,
            first: page.limit,
            after: page.after,
          );
        } on BeaconHierarchyCursorInvalidException {
          throw const FormatException('Invalid cursor');
        }
        return {
          'items': children.summaries.map(_childSummary).toList(),
          'nextCursor': switch (children.nextCursor) {
            null => null,
            final next => _cursor(page.cursorDomain, page.grantId, next),
          },
        };
      },
      optionalProperties: {
        'group': {'enum': _groups.keys.toList()},
      },
      itemFields: _childSummaryFields,
    ),
    'tentura_request_promotion_source': _participantTool(
      'Read the Discussion message a child Request would start from',
      (viewer, id, args, _) async {
        final message = _stringArgument(args, 'message_id');
        if (message == null) throw const FormatException('Expected message_id');
        // The app checks both only when the child is created; the text itself
        // belongs to admitted participants.
        if (!await _hierarchyCommands.effectiveAdmission(
          beaconId: id,
          viewerId: viewer,
        )) {
          throw requestShareUnavailable;
        }
        final facts = await _hierarchyCommands.loadPromotionSourceFacts(
          parentBeaconId: id,
          sourceMessageId: message,
        );
        if (facts == null ||
            !BeaconPromotionEligibilityPolicy.isEligible(facts)) {
          throw requestShareUnavailable;
        }
        final source = await _hierarchy.loadPromotionSource(
          parentBeaconId: id,
          sourceMessageId: message,
          viewerId: viewer,
        );
        final author = source.author;
        return {
          'sourceMessageId': source.sourceMessageId,
          'textPreview': _authored(
            source.textPreview,
            author.id,
            author.displayName,
          ),
          'author': {'id': author.id, 'displayName': author.displayName},
        };
      },
      targetFields: const {
        'message_id': {'type': 'string'},
      },
      output: const {
        'sourceMessageId': {'type': 'string'},
        'textPreview': {'type': 'object'},
        'author': {
          'type': 'object',
          'properties': {
            'id': {'type': 'string'},
            'displayName': _untrustedText,
          },
        },
      },
    ),
    'tentura_request_invite_candidates': _participantTool(
      'List Post members I can still consider inviting to my grown Request',
      (viewer, id, _, page) async {
        final (:items, :nextCursor) = _anchoredPage(
          page,
          await _authorInvites.budObservers(actorUserId: viewer, beaconId: id),
          (user) => user,
        );
        return {
          'items': [
            for (final user in items) {'userId': user},
          ],
          'nextCursor': nextCursor,
        };
      },
      itemFields: const {
        'userId': {'type': 'string'},
      },
    ),
    'tentura_post_request_candidates': _readTool(
      'List Post members I can invite when growing a Request from the Post',
      (agent, args) async {
        final id = _stringArgument(args, 'post_id');
        if (id == null) throw const FormatException('Expected post_id');
        final page = _pageRequest(agent, args, 'mcp-post-growth:$id');
        final List<PostBudInviteCandidate> candidates;
        try {
          candidates = await _growth.inviteCandidates(
            actorUserId: agent.user.id,
            postId: id,
          );
        } on BeaconChildCreateForbiddenException {
          throw postUnavailable;
        }
        final (:items, :nextCursor) = _anchoredPage(
          page,
          candidates,
          (candidate) => candidate.userId,
        );
        return {
          'items': [
            for (final candidate in items)
              {
                'userId': candidate.userId,
                'outcome': PostBudInviteOutcome.fromReason(
                  candidate.reason,
                ).name,
                'pretick': candidate.pretick,
                'hasWritten': candidate.hasWritten,
                'viaUserId': candidate.viaUserId,
              },
          ],
          'nextCursor': nextCursor,
        };
      },
      properties: const {
        'post_id': {'type': 'string'},
        ...McpPeopleReads._pageProperties,
      },
      requiredFields: const ['post_id'],
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: _participantPage({
        'userId': const {'type': 'string'},
        'outcome': {
          'enum': [for (final o in PostBudInviteOutcome.values) o.name],
        },
        'pretick': const {'type': 'boolean'},
        'hasWritten': const {'type': 'boolean'},
        'viaUserId': _planNullableString,
      }),
    ),
  };
}
