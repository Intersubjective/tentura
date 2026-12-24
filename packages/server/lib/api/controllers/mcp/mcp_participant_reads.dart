part of 'mcp_people_reads.dart';

const _nullableInt = {
  'type': ['integer', 'null'],
};
const _participantFields = {
  'userId': {'type': 'string'},
  'status': {'type': 'integer'},
  'roleLabel': {
    'type': ['object', 'null'],
  },
  'roomAccess': _nullableInt,
};
const _offerFields = {
  ..._participantFields,
  'offerKind': {'type': 'integer'},
  'stakeState': {'type': 'integer'},
  'responseType': _nullableInt,
  'admissionAction': _nullableInt,
  'backupDecisionPending': {
    'type': ['boolean', 'null'],
  },
};

_Json _offerState(HelpOfferWithCoordinationRow row) => {
  'userId': row.userId,
  'status': row.status,
  'roleLabel': row.roleLabel ?? '',
  'roomAccess': row.roomAccess,
  'offerKind': row.offerKind,
  'stakeState': row.stakeState,
  'responseType': row.responseType,
  'admissionAction': row.admissionAction,
  'backupDecisionPending': row.backupDecisionPending,
};

const _inviteFields = {
  'inviteId': {'type': 'string'},
  'note': {
    'type': ['object', 'null'],
  },
  'createdAt': {
    'type': ['string', 'null'],
    'format': 'date-time',
  },
};

extension _ParticipantReads on McpPeopleReads {
  Map<String, McpPrincipalTool> get _participantReads => {
    'tentura_my_author_invites': _readTool(
      'List my pending invitations from Request authors',
      (agent, args) async {
        final page = _pageRequest(agent, args, 'mcp-my-author-invites');
        final rows = await _authorInvites.myPendingInvites(
          actorUserId: agent.user.id,
        );
        final (:items, :nextCursor) = _page(page, rows, (i) => i.inviteId);
        return {
          'items': [
            for (final i in items)
              {
                'inviteId': i.inviteId,
                'requestId': i.beaconId,
                'beaconTitle': _authored(i.beaconTitle, i.inviterId, null),
                'inviterId': i.inviterId,
                'sourcePostId': i.sourcePostId,
                'note': switch (i.note) {
                  final text? => _authored(text, i.inviterId, null),
                  null => null,
                },
                'createdAt': i.createdAt.toUtc().toIso8601String(),
              },
          ],
          'nextCursor': nextCursor,
        };
      },
      properties: McpPeopleReads._pageProperties,
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: _participantPage(const {
        ..._inviteFields,
        'requestId': {'type': 'string'},
        'beaconTitle': _untrustedText,
        'inviterId': {'type': 'string'},
        'sourcePostId': {
          'type': ['string', 'null'],
        },
      }),
    ),
    'tentura_request_author_invites': _participantTool(
      'List the invitations I sent as Request author',
      (viewer, id, args, page) async {
        final rows = await _authorInvites.beaconInvites(
          actorUserId: viewer,
          beaconId: id,
        );
        final (:items, :nextCursor) = _page(page, rows, (i) => i.id);
        return {
          'items': [
            for (final i in items)
              {
                'inviteId': i.id,
                'inviteeId': i.inviteeId,
                'status': i.status.name,
                'note': switch (i.note) {
                  final text? => _authored(text, i.inviterId, null),
                  null => null,
                },
                'createdAt': i.createdAt?.toUtc().toIso8601String(),
              },
          ],
          'nextCursor': nextCursor,
        };
      },
      itemFields: const {
        ..._inviteFields,
        'inviteeId': {'type': 'string'},
        'status': {'type': 'string'},
      },
    ),
    'tentura_questions_access': _participantTool(
      'Read my Questions standing without opening the conversation',
      (viewer, id, args, page) =>
          _room.beaconLobbyAccess(beaconId: id, userId: viewer),
      output: const {
        'beaconId': {'type': 'string'},
        'canRead': {'type': 'boolean'},
        'canPost': {'type': 'boolean'},
        'messageCount': {'type': 'integer'},
        'unreadCount': {'type': 'integer'},
        'readOnlyReason': {
          'type': ['string', 'null'],
        },
        'isHelper': {'type': 'boolean'},
        'takesOffers': {'type': 'boolean'},
      },
    ),
    'tentura_request_offers': _participantTool(
      'List offers with their visible coordination state',
      (viewer, id, args, page) async {
        final rows = await _coordination.helpOffersWithCoordination(
          beaconId: id,
          viewerId: viewer,
        );
        final (:items, :nextCursor) = _page(page, rows, (row) => row.userId);
        return {
          'items': items.map(_offerState).toList(),
          'nextCursor': nextCursor,
        };
      },
      itemFields: _offerFields,
    ),
    'tentura_my_help_offer': _participantTool(
      'Read my own offer on a Request',
      (viewer, id, args, page) async {
        final row = await _coordination.myHelpOffer(
          beaconId: id,
          viewerId: viewer,
        );
        return {'offer': row == null ? null : _offerState(row)};
      },
      output: const {
        'offer': {
          'type': ['object', 'null'],
          'properties': _offerFields,
        },
      },
    ),
    'tentura_help_offers': _participantTool(
      'List visible helper IDs and offer statuses',
      (viewer, id, args, page) async {
        final rows = await _beacons.helpOffers(
          viewerId: viewer,
          beaconId: id,
          after: page.after,
          limit: page.limit + 1,
        );
        if (rows == null) throw requestShareUnavailable;
        final (:items, :nextCursor) = _page(page, rows, (row) => row.userId);
        return {
          'items': [
            for (final row in items)
              {'userId': row.userId, 'status': row.status},
          ],
          'nextCursor': nextCursor,
        };
      },
      itemFields: const {
        'userId': {'type': 'string'},
        'status': {'type': 'integer'},
      },
    ),
    for (final (name, title, acquaintances) in [
      (
        'tentura_request_roster',
        'List admitted helper IDs on a Request',
        false,
      ),
      (
        'tentura_team_acquaintances',
        'List admitted helpers I trust or have worked with',
        true,
      ),
    ])
      name: _participantTool(
        title,
        (viewer, id, args, page) async {
          final rows = await _beacons.admittedHelpers(
            acquaintancesOnly: acquaintances,
            viewerId: viewer,
            beaconId: id,
            after: page.after,
            limit: page.limit + 1,
          );
          if (rows == null) throw requestShareUnavailable;
          final (:items, :nextCursor) = _page(page, rows, (user) => user);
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
    'tentura_request_participants': _participantTool(
      'List participants in my Request room',
      (viewer, id, args, page) async {
        final rows = await _room.listParticipants(beaconId: id, userId: viewer);
        final (:items, :nextCursor) = _page(
          page,
          rows,
          (row) =>
              _stringArgument(row, 'userId') ??
              (throw StateError('Missing participant ID')),
        );
        return {
          'items': [
            for (final row in items)
              {for (final key in _participantFields.keys) key: row[key]},
          ],
          'nextCursor': nextCursor,
        };
      },
      itemFields: _participantFields,
    ),
    'tentura_request_update_seen_by': _participantTool(
      'List who has seen the latest update of a Request I run or wrote',
      (viewer, id, args, page) async => {
        'items': [
          for (final reader in await _room.listLatestUpdateReaders(
            beaconId: id,
            userId: viewer,
          ))
            {
              'userId': reader.userId,
              'seenAt': reader.lastSeenAt.toUtc().toIso8601String(),
            },
        ],
      },
      output: const {
        'items': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'userId': {'type': 'string'},
              'seenAt': {'type': 'string'},
            },
          },
        },
      },
    ),
    'tentura_participant_room_access': _participantTool(
      'Read visible room access for a Request participant',
      (viewer, id, args, page) async {
        final user = _stringArgument(args, 'user_id');
        if (user == null || user.isEmpty) {
          throw const FormatException('Expected user_id');
        }
        return {
          'roomAccess': await _room.participantRoomAccess(
            beaconId: id,
            viewerId: viewer,
            userId: user,
          ),
        };
      },
      targetFields: const {
        'user_id': {'type': 'string'},
      },
      output: const {'roomAccess': _nullableInt},
    ),
  };

  McpPrincipalTool _participantTool(
    String title,
    Future<_Json> Function(String, String, _Json, _PageRequest) read, {
    _Json targetFields = const {},
    _Json optionalProperties = const {},
    _Json? itemFields,
    _Json? output,
  }) {
    final fields = output ?? _participantPage(itemFields);
    return _readTool(
      title,
      (agent, args) async {
        final id = _requestId(args);
        final viewer = agent.user.id;
        final page = _pageRequest(agent, args, 'mcp-participants:$title:$id');
        if (await _beacons.readRequest(beaconId: id, viewerId: viewer) ==
            null) {
          throw requestShareUnavailable;
        }
        try {
          return await read(viewer, id, args, page);
        } on UnauthorizedException {
          throw requestShareUnavailable;
        } on IdNotFoundException {
          throw requestShareUnavailable;
        }
      },
      properties: {
        'request_id': const {'type': 'string'},
        ...optionalProperties,
        ...targetFields,
        if (itemFields != null) ...McpPeopleReads._pageProperties,
      },
      requiredFields: ['request_id', ...targetFields.keys],
      closed: true,
      outputFields: fields.keys.toList(),
      outputProperties: fields,
    );
  }
}

_Json _participantPage(_Json? itemFields) => {
  'items': {
    'type': 'array',
    'items': {'type': 'object', 'properties': itemFields},
  },
  'nextCursor': {
    'type': ['string', 'null'],
  },
};
