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
  };
}
