part of 'mcp_people_reads.dart';

const _fieldPage = {
  'cursor': {'type': 'string'},
  'limit': {'type': 'integer', 'minimum': 1, 'maximum': 20},
};
const _fieldString = {'type': 'string', 'minLength': 1};

extension _FieldReads on McpPeopleReads {
  // Preserve the app's ordering rather than sorting these lists by ID.
  _Json _orderedPage(_PageRequest request, String key, Iterable<Object> rows) {
    final offset = int.parse(request.after ?? '0');
    final window = rows.skip(offset).take(request.limit + 1).toList();
    return {
      key: window.take(request.limit).toList(),
      'nextCursor': window.length > request.limit
          ? _cursor(
              request.cursorDomain,
              request.grantId,
              '${offset + request.limit}',
            )
          : null,
    };
  }

  Map<String, McpPrincipalTool> get _fieldReads => {
    'tentura_field_anchors': _readTool('Read my current Field positions', (
      agent,
      args,
    ) async {
      final field = await _field.readSnapshot(
        viewerId: agent.user.id,
        context: kConstellationContext,
        params: (
          filters: ConstellationFieldMembershipFilters.defaults,
          projection: ConstellationProjection.anchors,
        ),
      );
      final projection = field.anchorProjection;
      return {
        'revision': projection.revision.toDecimalString(),
        'anchors': [
          for (final a in projection.anchors)
            {
              'targetKind': a.target.kind.wireValue,
              'targetId': a.target.id,
              'xUnits': a.position.xUnits,
              'yUnits': a.position.yUnits,
              'revision': a.revision.toDecimalString(),
            },
        ],
      };
    }, outputFields: const ['anchors', 'revision']),
    'tentura_field_requests': _readTool(
      'Refresh selected visible Field Requests',
      (agent, args) async {
        final ids = args['ids'];
        if (ids is! List<Object?> || !ids.every((id) => id is String)) {
          throw const FormatException('Expected Request IDs');
        }
        final requests = await _fieldRequests.discoverableRequestsByIds(
          viewerId: agent.user.id,
          beaconIds: ids.whereType<String>().toSet(),
          filters: ConstellationFieldMembershipFilters.defaults,
        );
        return {
          'requests': [
            for (final r in requests)
              {
                'id': r.id,
                'authorId': r.authorId,
                'title': _authored(r.title, r.authorId, null),
              },
          ],
        };
      },
      properties: const {
        'ids': {
          'type': 'array',
          'items': _fieldString,
          'minItems': 1,
          'maxItems': 100,
        },
      },
      requiredFields: const ['ids'],
      outputFields: const ['requests'],
    ),
    'tentura_field_tag_magnets': _readTool(
      'List my Field tag magnets',
      (agent, args) async => {
        'magnets': [
          for (final m in await _magnets.list(viewerId: agent.user.id))
            m.toJson(),
        ],
      },
      outputFields: const ['magnets'],
    ),
    'tentura_field_snapshots': _readTool(
      'List my favourite and recent saved Field layouts',
      (agent, args) async {
        final page = _pageRequest(agent, args, 'field-snapshots', maximum: 20);
        final snapshots = await _snapshots.list(viewerId: agent.user.id);
        return _orderedPage(
          page,
          'snapshots',
          snapshots.map(
            (s) => {
              'id': s.id,
              'kind': s.kind.index,
              'reason': s.reason.index,
              'anchorCount': s.anchorCount,
              'createdAt': s.createdAt.toUtc().toIso8601String(),
            },
          ),
        );
      },
      properties: _fieldPage,
      outputFields: const ['snapshots', 'nextCursor'],
    ),
    'tentura_field_hidden_items': _readTool(
      'List items hidden from my Field',
      (agent, args) async {
        final page = _pageRequest(agent, args, 'field-hidden');
        final rows = await _visibility.hiddenItems(viewerId: agent.user.id);
        return _orderedPage(
          page,
          'items',
          rows.map(
            (r) => {
              'targetKind': r.targetKind.value,
              'targetId': r.targetId,
              'authorId': r.authorId,
              'title': _authored(r.title, r.authorId, null),
              'hiddenAt': r.hiddenAt.toIso8601String(),
              'expiresAt': r.expiresAt?.toIso8601String(),
            },
          ),
        );
      },
      properties: McpPeopleReads._pageProperties,
      outputFields: const ['items', 'nextCursor'],
    ),
    'tentura_person_field_items': _readTool(
      'Read a person’s visible Field items by bucket',
      _personFieldItems,
      properties: const {
        ..._fieldPage,
        'person_id': _fieldString,
        'bucket': {
          'enum': ['active', 'closed', 'hidden'],
        },
        'query': {'type': 'string'},
      },
      requiredFields: const ['person_id', 'bucket'],
      outputFields: const ['items', 'counts', 'nextCursor'],
    ),
    'tentura_field_search': _readTool(
      'Search Field people, Requests and Chats (limit per section)',
      _fieldSearch,
      properties: const {
        ..._fieldPage,
        'query': _fieldString,
        'context': {'type': 'string'},
      },
      requiredFields: const ['query'],
      outputFields: const [
        'people',
        'requests',
        'posts',
        'availability',
        'emptyReason',
        'nextCursor',
      ],
    ),
    'tentura_person_tags_of': _readTool(
      'List my tags for one person',
      (agent, args) async {
        final person = _stringArgument(args, 'person_id');
        if (person == null) throw const FormatException('Expected person_id');
        final owner = agent.user.id;
        return {
          'own': await _tags.tagIdsOf(ownerId: owner, personId: person),
          'auto': [
            for (final tag in await _tags.autoTagsOf(
              ownerId: owner,
              personId: person,
            ))
              tag.toJson(),
          ],
        };
      },
      properties: const {'person_id': _fieldString},
      requiredFields: const ['person_id'],
      outputFields: const ['own', 'auto'],
    ),
    'tentura_person_tag_memberships': _readTool(
      'List members of my tag with membership sources',
      (agent, args) async {
        final id = _stringArgument(args, 'tag_id');
        if (id == null) throw const FormatException('Expected tag_id');
        final page = _pageRequest(agent, args, 'tag-members:$id');
        final rows = await _tags.memberships(ownerId: agent.user.id);
        return _orderedPage(page, 'members', [
          for (final row in rows)
            if (row.tagId == id)
              for (final member in row.members) member.toJson(),
        ]);
      },
      properties: const {
        ...McpPeopleReads._pageProperties,
        'tag_id': _fieldString,
      },
      requiredFields: const ['tag_id'],
      outputFields: const ['members', 'nextCursor'],
    ),
    'tentura_person_tag_suggestion_state': _readTool(
      'Read my tag suggestion preference and cooldown',
      (agent, args) async =>
          (await _tags.suggestionState(ownerId: agent.user.id)).toJson(),
      outputFields: const ['canSuggest', 'disabled', 'silencedUntil'],
    ),
    'tentura_person_auto_tags': _readTool(
      'List my automatic tags with counts and filter preferences',
      (agent, args) async => {
        'tags': [
          for (final tag in await _tags.autoTags(ownerId: agent.user.id))
            tag.toJson(),
        ],
      },
      outputFields: const ['tags'],
    ),
    'tentura_person_auto_tag_members': _readTool(
      'List people in one of my automatic tags',
      (agent, args) async {
        final kind = args['kind'];
        if (kind is! int) throw const FormatException('Expected kind');
        final page = _pageRequest(agent, args, 'auto-members:$kind');
        return _orderedPage(
          page,
          'personIds',
          await _tags.autoTagMembers(ownerId: agent.user.id, kind: kind),
        );
      },
      properties: const {
        ...McpPeopleReads._pageProperties,
        'kind': {'type': 'integer', 'minimum': 0, 'maximum': 8},
      },
      requiredFields: const ['kind'],
      outputFields: const ['personIds', 'nextCursor'],
    ),
  };

  Future<_Json> _personFieldItems(AuthenticatedAgent agent, _Json args) async {
    final person = _stringArgument(args, 'person_id');
    final bucket = PersonFieldBucket.values
        .where((b) => b.name == args['bucket'])
        .firstOrNull;
    if (person == null || bucket == null) {
      throw const FormatException('Expected person and bucket');
    }
    final query = _stringArgument(args, 'query') ?? '';
    final page = _pageRequest(
      agent,
      args,
      jsonEncode(['person-items', person, bucket.name, query]),
      maximum: 20,
    );
    PersonFieldCursor? cursor;
    if (page.after case final token?) {
      final parts = token.split('/');
      cursor = (activityAt: DateTime.parse(parts.first), id: parts.last);
    }
    final result = await _visibility.personItems(
      viewerId: agent.user.id,
      personId: person,
      bucket: bucket,
      query: query,
      cursor: cursor,
    );
    final rows = result.items.take(page.limit).toList();
    return {
      'items': [
        for (final r in rows)
          {
            'id': r.id,
            'kind': r.kind.value,
            'authorId': r.authorId,
            'title': _authored(r.title, r.authorId, null),
            'rootExcerpt': _authored(r.rootExcerpt, r.authorId, null),
            'status': r.status,
            'hidden': r.hidden,
            'canHide': r.canHide,
            'lastActivityAt': r.lastActivityAt.toIso8601String(),
          },
      ],
      'counts': {
        'active': result.counts.active,
        'hidden': result.counts.hidden,
        'closed': result.counts.closed,
      },
      'nextCursor':
          result.nextCursor != null || result.items.length > rows.length
          ? _cursor(
              page.cursorDomain,
              page.grantId,
              '${rows.last.lastActivityAt.toIso8601String()}/${rows.last.id}',
            )
          : null,
    };
  }

  Future<_Json> _fieldSearch(AuthenticatedAgent agent, _Json args) async {
    final query = _stringArgument(args, 'query') ?? '';
    final context = _stringArgument(args, 'context') ?? kConstellationContext;
    final page = _pageRequest(
      agent,
      args,
      jsonEncode(['field-search', context, query]),
      maximum: 20,
    );
    final FieldSearchPage found;
    try {
      found = await _search.search(
        viewerId: agent.user.id,
        context: context,
        query: query,
        cursor: page.after,
        limit: page.limit,
      );
    } on FieldSearchStaleException {
      throw _staleCursor;
    }
    final (:matches, :availability, :emptyReason, :nextCursor) = found;
    return {
      'people': matches.people.map(_foundPerson).toList(),
      'requests': [
        for (final (item: r, :reason) in matches.requests)
          {
            'id': r.id,
            'authorId': r.authorId,
            'title': _authored(r.title, r.authorId, null),
            'hidden': r.hidden,
            'status': r.status,
            'reason': reason.name,
          },
      ],
      'posts': [
        for (final (item: p, :reason) in matches.posts)
          {
            'id': p.id,
            'authorId': p.authorId,
            'rootExcerpt': _authored(p.rootExcerpt, p.authorId, null),
            'hidden': p.hidden,
            'status': p.status,
            'reason': reason.name,
          },
      ],
      'availability': availability.name,
      'emptyReason': emptyReason?.name,
      // The signature binds the position to the grant.
      'nextCursor': nextCursor == null
          ? null
          : _cursor(page.cursorDomain, page.grantId, nextCursor),
    };
  }
}

_Json _foundPerson(FieldSearchPersonMatch match) {
  final (item: person, :reason, :quote) = match;
  return {
    'id': person.id,
    'displayName': _authored(
      person.displayName ?? '',
      person.id,
      person.displayName,
    ),
    'handle': person.handle,
    'reason': reason.name,
    'quote': quote == null
        ? null
        : {
            ...visibleStatementJson(quote.statement),
            'source': quote.statement.source.name,
            'highlights': [
              for (final span in quote.highlights)
                {'start': span.start, 'end': span.end, 'kind': span.kind},
            ],
          },
  };
}
