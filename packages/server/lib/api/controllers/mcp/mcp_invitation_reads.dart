part of 'mcp_people_reads.dart';

_Json _sharedEntry(String id, String name, String owner) => {
  'id': id,
  'displayName': _authored(name, null, owner),
  'ownerDisplayName': _authored(owner, null, owner),
};

extension _InvitationReads on McpPeopleReads {
  _Json _invitation(UserEntity owner, OwnerInvitation row) => {
    'id': row.id,
    'phantom_id': row.phantomId,
    'created_at': row.created.toIso8601String(),
    if (row.invitedId != null) ...{
      'invited_id': row.invitedId,
      'accepted_at': row.acceptedAt?.toIso8601String(),
    },
    'expires_at': row.phantomId == null && row.invitedId == null
        ? row.created.add(_invitationTTL).toIso8601String()
        : null,
    'addressee_name': switch (row.name) {
      null => null,
      final name => _authored(name, owner.id, owner.displayName),
    },
  };

  Map<String, McpPrincipalTool> get _invitationReads => {
    'tentura_invitation_get': _readTool(
      'Read my pending invitation',
      (agent, args) async {
        final id = _stringArgument(args, 'id');
        if (id == null) throw const FormatException('Expected id');
        final rows = await _invitations(
          agent.user.id,
          clock.now().subtract(_invitationTTL),
          id: id,
          limit: 1,
        );
        if (rows.isEmpty) {
          throw const McpPrivateWriteRefusal({'code': 'not_found'});
        }
        final row = rows.single;
        if (InvitationEntity.hasExpired(
          createdAt: row.created,
          phantomId: row.phantomId,
          ttl: _invitationTTL,
        )) {
          throw const McpPrivateWriteRefusal({'code': 'expired'});
        }
        return _invitation(agent.user, row);
      },
      properties: const {
        'id': {'type': 'string'},
      },
      requiredFields: const ['id'],
      outputFields: const ['id', 'addressee_name', 'created_at', 'expires_at'],
    ),
    'tentura_invitations_list': _readTool(
      'List my pending and accepted invitations and ordinary lifetime',
      (agent, args) async {
        final request = _pageRequest(agent, args, 'mcp-invitations');
        final rows = await _invitations(
          agent.user.id,
          clock.now().subtract(_invitationTTL),
          after: request.after,
          limit: request.limit + 1,
        );
        final page = _page(request, rows, (row) => row.id);
        return {
          'invitations': [
            for (final row in page.items) _invitation(agent.user, row),
          ],
          'ttl_hours': _invitationTTL.inHours,
          'nextCursor': page.nextCursor,
        };
      },
      properties: McpPeopleReads._pageProperties,
      outputFields: const ['invitations', 'ttl_hours', 'nextCursor'],
    ),
    'tentura_invite_prompt_states': _readTool(
      'Read my invite seed prompts',
      (agent, args) async {
        final ids = args['subject_ids'];
        if (ids is! List<Object?> || ids.length > 100) {
          throw const FormatException('Expected up to 100 subjects');
        }
        final states = await _seeds.promptStatesFor(
          actorId: agent.user.id,
          subjectIds: [
            for (final id in ids)
              if (id is String)
                id
              else
                throw const FormatException('Expected subject ID'),
          ],
        );
        return {
          'prompts': [
            for (final state in states)
              {
                'inviterUserId': state.inviterUserId,
                'inviteeUserId': state.inviteeUserId,
                'state': state.state.name,
                'slugs': state.slugs,
              },
          ],
        };
      },
      properties: const {
        'subject_ids': {
          'type': 'array',
          'maxItems': 100,
          'items': {'type': 'string'},
        },
      },
      requiredFields: const ['subject_ids'],
      outputFields: const ['prompts'],
    ),
    'tentura_joiner_review': _readTool(
      'Review map owners and link proposals for me',
      (agent, args) async {
        final review = await _merges.joinerReview(agent.user.id);
        final proposals = _page(
          _pageRequest(agent, args, 'mcp-review-proposals'),
          review.pendingProposals,
          (p) => p.id,
        );
        final owners = _page(
          _pageRequest(agent, args, 'mcp-review-owners', prefix: 'owners_'),
          review.owners,
          (o) => o.id,
        );
        return {
          'acknowledged': review.acknowledged,
          'count': review.owners.length,
          'owners': [
            for (final o in owners.items)
              {'id': o.id, 'title': _authored(o.title, o.id, o.title)},
          ],
          'pendingProposals': [
            for (final p in proposals.items)
              {'id': p.id, 'ownerTitle': _authored(p.ownerTitle, null, null)},
          ],
          'nextCursor': proposals.nextCursor,
          'ownersNextCursor': owners.nextCursor,
        };
      },
      properties: {
        ...McpPeopleReads._pageProperties,
        for (final entry in McpPeopleReads._pageProperties.entries)
          'owners_${entry.key}': entry.value,
      },
      outputFields: const [
        'acknowledged',
        'pendingProposals',
        'owners',
        'count',
      ],
    ),
    'tentura_phantom_hidden_entries': _readTool(
      'List entries I hid from my map',
      (agent, args) async {
        final page = _page(
          _pageRequest(agent, args, 'mcp-hidden-entries'),
          await _phantoms.hiddenSharedEntries(viewerId: agent.user.id),
          (row) => row.id,
        );
        return {
          'entries': [
            for (final row in page.items)
              _sharedEntry(row.id, row.displayName, row.ownerDisplayName),
          ],
          'nextCursor': page.nextCursor,
        };
      },
      properties: McpPeopleReads._pageProperties,
      outputFields: const ['entries', 'nextCursor'],
    ),
  };
}
