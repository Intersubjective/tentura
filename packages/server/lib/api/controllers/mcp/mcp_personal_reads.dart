part of 'mcp_people_reads.dart';

const _personalBoolean = {'type': 'boolean'};
const _personalInteger = {'type': 'integer'};
const _personalMinute = {
  'type': ['integer', 'null'],
};
const _personalNames = {'type': 'array', 'items': _activityString};

const _blockedPerson = {'id': _activityString, 'displayName': _untrustedText};
const _blockPreviewFields = {
  'cascadeCandidateCount': _personalInteger,
  'cascadeCapped': _personalBoolean,
  'openCommitmentCount': _personalInteger,
  'willWithdrawEdge': _personalBoolean,
};
const _settingsFields = {
  'displayName': _untrustedText,
  'bio': _untrustedText,
  'handle': _activityNullableString,
  'discoverability': _personalBoolean,
  'availability': {
    'type': 'object',
    'properties': {
      'isLimited': _personalBoolean,
      'resumeOn': _activityNullableString,
    },
  },
  'noisyWallEnabled': _personalBoolean,
  'notifications': {
    'type': 'object',
    'properties': {
      'accountId': _activityString,
      'pushCategories': _personalNames,
      'emailCategories': _personalNames,
      'mutedInAppEventClasses': _personalNames,
      'quietHoursStart': _personalMinute,
      'quietHoursEnd': _personalMinute,
      'tzOffsetMinutes': _personalInteger,
      'emailDigest': _activityString,
      'statementReviewDigest': _personalBoolean,
      'snoozeUntil': _activityNullableString,
      'lockScreenSafe': _personalBoolean,
      'locale': _activityString,
    },
  },
};

/// The caller's own settings and blocks, as the app shows them.
extension _PersonalReads on McpPeopleReads {
  Map<String, McpPrincipalTool> get _personalReads => {
    'tentura_personal_settings': _readTool(
      'Read my profile, availability, discovery and notification settings',
      _personalSettings,
      closed: true,
      outputFields: _settingsFields.keys.toList(),
      outputProperties: _settingsFields,
    ),
    'tentura_blocks_list': _readTool(
      'List the people I blocked directly',
      (agent, args) async {
        final page = _pageRequest(agent, args, 'mcp-blocks');
        final intents = {
          for (final row in await _blocks.listIntents(agent.user.id))
            row.blockedId: row,
        };
        return _blockedPage(
          page,
          intents.keys,
          (id) => blockIntentJson(intents[id]!),
        );
      },
      properties: McpPeopleReads._pageProperties,
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: _participantPage(const {
        ..._blockedPerson,
        'cascadeMode': _personalInteger,
        'inheritedCount': _personalInteger,
        'cascadeCapped': _personalBoolean,
        'cascadePending': _personalBoolean,
      }),
    ),
    'tentura_block_inherited': _readTool(
      'List the people blocked because I blocked one person',
      (agent, args) async {
        final origin = _stringArgument(args, 'origin_id');
        if (origin == null) throw const FormatException('Expected origin_id');
        final page = _pageRequest(agent, args, 'mcp-block-inherited:$origin');
        final rows = await _blocks.listInherited(
          blockerId: agent.user.id,
          originId: origin,
        );
        return _blockedPage(page, rows.map((row) => row.blockedId));
      },
      properties: const {
        'origin_id': _activityString,
        ...McpPeopleReads._pageProperties,
      },
      requiredFields: const ['origin_id'],
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: _participantPage(_blockedPerson),
    ),
    'tentura_block_preview': _readTool(
      'Preview what blocking a person would change, without blocking',
      (agent, args) async {
        final viewer = agent.user.id;
        final person = _personId(args);
        final cascade = _expansion(args, 'cascade');
        if (person == viewer || (await _publicNames([person])).isEmpty) {
          throw mcpPersonUnavailable;
        }
        return blockPreviewJson(
          await _blocks.preview(
            blockerId: viewer,
            blockedId: person,
            cascadeMode: cascade ? 1 : 0,
          ),
        );
      },
      properties: const {
        'person_id': _activityString,
        'cascade': _personalBoolean,
      },
      requiredFields: const ['person_id'],
      closed: true,
      outputFields: _blockPreviewFields.keys.toList(),
      outputProperties: _blockPreviewFields,
    ),
  };

  Future<_Json> _personalSettings(AuthenticatedAgent agent, _Json args) async {
    if (args.isNotEmpty) throw const FormatException('Expected no arguments');
    final owner = agent.user;
    final availability = userAvailabilityEntityToPublicRecord(
      entity: (await _availability.fetchByUserIds({owner.id}))[owner.id],
      todayUtc: publicUserAvailabilityTodayUtc(clock.now()),
    );
    return {
      'displayName': _authored(owner.displayName, owner.id, owner.displayName),
      'bio': _authored(owner.description, owner.id, owner.displayName),
      'handle': owner.handle.isEmpty ? null : owner.handle,
      'discoverability': await _discoverability.getForAccount(owner.id),
      'availability': {
        'isLimited': availability?.isLimited ?? false,
        'resumeOn': switch (availability?.resumeOn) {
          final date? => utcCalendarDateToWireString(date),
          null => null,
        },
      },
      'noisyWallEnabled': await _trustPreferences.noisyWallEnabled(
        actorId: owner.id,
      ),
      'notifications': mapNotificationPreferences(
        await _notificationPreferences.getForAccount(owner.id),
      ),
    };
  }

  /// Display names by ID; accounts that no longer exist are absent.
  Future<Map<String, String>> _publicNames(Iterable<String> ids) async => {
    for (final MapEntry(:key, :value)
        in (await _profileLookup.userPublicRecordsByIds(
          ids: ids,
          reciprocalPeerIds: const {},
        )).entries)
      key: value.displayName,
  };

  Future<_Json> _blockedPage(
    _PageRequest request,
    Iterable<String> ids, [
    _Json Function(String id)? details,
  ]) async {
    final names = await _publicNames(ids);
    final (:items, :nextCursor) = _page(request, names.entries, (p) => p.key);
    return {
      'items': [
        for (final MapEntry(key: id, value: name) in items)
          {
            'id': id,
            'displayName': _authored(name, id, name),
            ...?details?.call(id),
          },
      ],
      'nextCursor': nextCursor,
    };
  }
}
