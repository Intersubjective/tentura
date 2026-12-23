part of 'mcp_people_reads.dart';

const _factString = {'type': 'string'};
const _factInteger = {'type': 'integer'};
const _factNullableInteger = {
  'type': ['integer', 'null'],
};
const _factTarget = {'request_id': _factString, 'fact_id': _factString};
const _factItems = {
  'type': 'array',
  'items': {'type': 'object'},
};
const _factPage = {
  'items': _factItems,
  'nextCursor': {
    'type': ['string', 'null'],
  },
};
const _factFields = {
  'id': _factString,
  'beaconId': _factString,
  'factText': _untrustedText,
  'visibility': _factInteger,
  'revisionSeq': _factInteger,
  'pinnedBy': _factString,
  'lastEditedBy': {
    'type': ['string', 'null'],
  },
  'originBeaconKind': _factNullableInteger,
  'attachments': _readAttachments,
};

extension _FactReads on McpPeopleReads {
  Map<String, McpPrincipalTool> get _factReads => {
    'tentura_facts_list': _factTool(
      'List visible facts in a Request, Post or own draft',
      (agent, args) async {
        final id = _requestId(args);
        final page = _pageRequest(agent, args, 'mcp-facts:$id');
        final rows = await _facts.list(beaconId: id, userId: agent.user.id);
        final (:items, :nextCursor) = _anchoredPage(
          page,
          rows,
          (r) => r['id'].toString(),
        );
        return {
          'items': items.map(_factView).toList(),
          'nextCursor': nextCursor,
        };
      },
      inputs: const {'request_id': _factString},
      optional: McpPeopleReads._pageProperties,
      output: _factPage,
    ),
    'tentura_facts_saved': _factTool(
      'List personal saved Facts, newest save first',
      (agent, args) async {
        final page = _pageRequest(agent, args, 'mcp-facts-saved');
        final rows = await _savedFacts.list(userId: agent.user.id);
        final (:items, :nextCursor) = _anchoredPage(
          page,
          rows,
          (r) => r['factCardId'].toString(),
        );
        return {
          'items': [
            for (final row in items)
              {
                'factCardId': row['factCardId'],
                'available': row['available'],
                if (row['available'] == true) ...{
                  'beaconId': row['beaconId'],
                  'beaconKind': row['beaconKind'],
                  if (row['factText'] case final String text)
                    'factText': _authored(text, null, null),
                  'attachments': _factAttachments(row),
                },
              },
          ],
          'nextCursor': nextCursor,
        };
      },
      inputs: const {},
      optional: McpPeopleReads._pageProperties,
      output: _factPage,
    ),
    'tentura_fact_get': _factTool(
      'Read a current fact and its attachment metadata',
      (agent, args) async {
        final factId = _factArgument(args, 'fact_id');
        final rows = await _facts.list(
          beaconId: _requestId(args),
          userId: agent.user.id,
        );
        final fact = rows.where((row) => row['id'] == factId).firstOrNull;
        if (fact == null) throw requestShareUnavailable;
        return _factView(fact);
      },
      inputs: _factTarget,
      output: _factFields,
    ),
    'tentura_fact_search': _factTool(
      'Search readable facts across Requests, Posts and own drafts',
      (agent, args) async {
        final rows = await _savedFacts.search(
          userId: agent.user.id,
          query: _factArgument(args, 'query'),
          excludeBeaconId: _stringArgument(args, 'exclude_request_id'),
        );
        return {
          'items': [
            for (final row in rows)
              {
                'factCardId': row['factCardId'],
                'beaconId': row['beaconId'],
                'beaconKind': row['beaconKind'],
                if (row['factText'] case final String text)
                  'factText': _authored(text, null, null),
              },
          ],
        };
      },
      inputs: const {'query': _factString},
      optional: const {'exclude_request_id': _factString},
      output: const {'items': _factItems},
    ),
    'tentura_fact_revisions': _factTool(
      'Page fact revisions and events newest first as a discussion or chat participant',
      (agent, args) async {
        final id = _requestId(args);
        final fact = _factArgument(args, 'fact_id');
        final page = _pageRequest(
          agent,
          args,
          'mcp-fact-history:$id:$fact',
          maximum: kFactHistoryPageSize,
        );
        final history = await _facts.history(
          beaconId: id,
          factCardId: fact,
          userId: agent.user.id,
          before: page.after,
          limit: page.limit,
        );
        return {
          'items': history.entries.map(_factEntry).toList(),
          'nextCursor': switch (history.nextCursor) {
            null => null,
            final String next => _cursor(page.cursorDomain, page.grantId, next),
          },
        };
      },
      inputs: _factTarget,
      optional: const {
        'cursor': _factString,
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': kFactHistoryPageSize,
        },
      },
      output: _factPage,
    ),
    'tentura_fact_origin': _factTool(
      'Check the direct source of a copied fact',
      (agent, args) async =>
          await _facts.origin(
            beaconId: _requestId(args),
            factCardId: _factArgument(args, 'fact_id'),
            userId: agent.user.id,
          ) ??
          {'available': false},
      inputs: _factTarget,
      output: const {
        'available': {'type': 'boolean'},
      },
      optionalOutput: const {
        'beaconId': _factString,
        'factCardId': _factString,
        'beaconKind': _factInteger,
        'changedSinceCopy': {'type': 'boolean'},
        'canSeeCopiedRevision': {'type': 'boolean'},
        'copiedRevisionSeq': _factNullableInteger,
      },
    ),
    'tentura_fact_copy_destinations': _factTool(
      'List writable destinations without copying the fact',
      (agent, args) async => {
        'items': await _facts.copyDestinations(
          sourceFactCardId: _factArgument(args, 'fact_id'),
          userId: agent.user.id,
        ),
      },
      inputs: const {'fact_id': _factString},
      output: const {'items': _factItems},
    ),
  };
}

String _factArgument(_Json args, String key) =>
    _stringArgument(args, key) ?? (throw FormatException('Expected $key'));

McpPrincipalTool _factTool(
  String title,
  Future<_Json> Function(AuthenticatedAgent, _Json) read, {
  required _Json inputs,
  required _Json output,
  _Json optional = const {},
  _Json optionalOutput = const {},
}) => _readTool(
  title,
  (agent, args) async {
    try {
      return await read(agent, args);
    } on BeaconFactCardRateLimitedException {
      throw const McpPrivateWriteRefusal({'code': 'rate_limited'});
    } on UnauthorizedException {
      throw requestShareUnavailable;
    } on IdNotFoundException {
      throw requestShareUnavailable;
    } on FactCopySourceUnavailableException {
      throw requestShareUnavailable;
    }
  },
  properties: {...inputs, ...optional},
  requiredFields: inputs.keys.toList(),
  closed: true,
  outputFields: output.keys.toList(),
  outputProperties: {...output, ...optionalOutput},
);

// Project only public fields: the app snapshot also includes storage locators
// and the source message, neither of which belongs in a Fact read.
_Json _factView(_Json row) {
  final author = row['lastEditedBy'] ?? row['pinnedBy'];
  return {
    for (final key in _factFields.keys)
      if (key != 'attachments' && key != 'factText') key: row[key],
    if (row['factText'] case final String text)
      'factText': _authored(text, author is String ? author : null, null),
    'attachments': _factAttachments(row),
  };
}

List<_Json> _factAttachments(_Json row) {
  final files = _decodedJson(row['attachmentsJson'], const <Object?>[]);
  return [
    if (files is List<Object?>)
      for (final file in files.whereType<_Json>())
        {
          for (final key in _readAttachmentFields.keys) key: file[key],
        },
  ];
}

_Json _factEntry(BeaconFactHistoryEntry entry) => {
  'actorId': entry.actorId,
  'createdAt': entry.createdAt.toUtc().toIso8601String(),
  ...switch (entry) {
    BeaconFactHistoryRevision() => {
      'entry': 'revision',
      'seq': entry.seq,
      'kind': entry.kind,
      'factText': _authored(entry.factText, entry.actorId, entry.actorTitle),
      'restoredFromSeq': entry.restoredFromSeq,
    },
    BeaconFactHistoryEvent() => {
      'entry': 'event',
      'kind': entry.type,
      'visibilityFrom': entry.visibilityFrom,
      'visibilityTo': entry.visibilityTo,
    },
  },
};
