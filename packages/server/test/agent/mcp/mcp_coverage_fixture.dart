import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../../tool/check_mcp_coverage.dart' show runCoverageAudit;

typedef InventoryJson = Map<String, Object?>;

const repoRoot = '../..';
const plans = '$repoRoot/docs/plans';
const checker = 'tool/check_mcp_coverage.dart';
const statuses = {'full', 'partial', 'missing', 'excluded'};

const retiredTaxonomyTools = {
  'tentura_capability_set_viewer_visible',
  'tentura_invite_prompt_states',
  'tentura_invite_seed_prompt_answer',
  'tentura_invite_seed_prompt_skip',
  'tentura_person_private_labels',
  'tentura_person_private_labels_set',
  'tentura_person_tag_evidence',
  'tentura_request_review_revoke',
  'tentura_routing_mute_set',
  'tentura_routing_mutes',
  'tentura_seed_routing_attestation',
};

/// Verify each optional input before comparing historical contracts, keeping
/// original required fields, outputs and replay calls intact.
InventoryJson beforeHideAndTrustOptions(InventoryJson tools) {
  final restored = {...tools};
  for (final name in const [
    'tentura_field_hide',
    'tentura_disconnect',
    'tentura_block',
    'tentura_phantom_unmerge',
  ]) {
    final tool = tools[name]! as InventoryJson;
    final input = tool['inputSchema']! as InventoryJson;
    final properties = {...input['properties']! as InventoryJson};
    final hide = name == 'tentura_field_hide';
    final key = hide ? 'duration' : 'confirm_trust_loss';
    expect(
      properties.remove(key),
      hide
          ? {
              'type': 'string',
              'enum': ['DAY', 'WEEK', 'FOREVER'],
            }
          : {'type': 'boolean'},
      reason: name,
    );
    expect(input['required'], isNot(contains(key)), reason: name);
    restored[name] = {
      ...tool,
      'inputSchema': {...input, 'properties': properties},
    };
  }
  return restored;
}

// The historical digests include the few descriptions present at the time.
// Project only input parameter annotations back to that text, never a property
// named "description", a constraint, an output or a recorded call. Live parity
// still compares the complete, documented schema to the current snapshot.
final _historicalTools =
    (jsonDecode(
              File(
                'test/statement_search/previous_tool_contract.json',
              ).readAsStringSync(),
            )
            as InventoryJson)['schemas']!
        as InventoryJson;

InventoryJson beforeToolHelp(InventoryJson tools) => {
  for (final MapEntry(:key, :value) in tools.entries)
    key: {
      ...value! as InventoryJson,
      'inputSchema': _historicalInputSchema(
        (value as InventoryJson)['inputSchema']! as InventoryJson,
        (_historicalTools[key] as InventoryJson?)?['inputSchema'],
      ),
    },
};

InventoryJson _historicalInputSchema(InventoryJson schema, Object? previous) {
  final old = previous as InventoryJson?;
  final fields = old?['properties'] as InventoryJson?;
  return {
    // Some historical digests hash jsonEncode directly, including key order.
    for (final MapEntry(:key, :value) in schema.entries)
      if (key != 'description')
        key: value
      else if (old?['description'] case final String text)
        key: text,
    if (schema['properties'] case final InventoryJson properties)
      'properties': {
        for (final MapEntry(:key, :value) in properties.entries)
          key: _historicalInputSchema(value! as InventoryJson, fields?[key]),
      },
    for (final key in ['items', 'additionalProperties'])
      if (schema[key] case final InventoryJson child)
        key: _historicalInputSchema(child, old?[key]),
  };
}

/// Validate the exact reviewed removals before comparing historical digests.
/// Only return the old contracts for the tools affected by retirement.
InventoryJson beforeTaxonomyRetirement(InventoryJson documented) {
  final current = beforeToolHelp(documented);
  final original = _historicalTools;
  final restored = beforeHideAndTrustOptions(current);
  for (final name in retiredTaxonomyTools) {
    expect(current, isNot(contains(name)));
    expect(original, contains(name));
    restored[name] = original[name];
  }
  const input = 'inputSchema.properties';
  final changes = {
    'tentura_people_add': ['$input.rows.items.properties.capabilities'],
    'tentura_person_update': ['$input.capabilities'],
    for (final name in [
      'request_draft',
      'request_edit',
      'request_create_child',
      'post_create_request',
    ])
      'tentura_$name': ['$input.needs', '$input.primary_need'],
    'tentura_request_review_act': ['$input.tags'],
    'tentura_share_update': ['$input.reasons', 'legacyCalls.0.reasons'],
    'tentura_request_forward_tree': [
      'outputSchema.properties.items.items.properties.reasons',
    ],
    'tentura_request_inbound_forwards': [
      'outputSchema.properties.items.items.properties.reasons',
    ],
    'tentura_request_descendants': [
      'outputSchema.properties.items.items.properties.needs',
    ],
    'tentura_request_child_preview': [
      'outputSchema.properties.needs',
      'outputSchema.required.needs',
    ],
    'tentura_person_get': ['outputSchema.oneOf.0.required.help_tags'],
    'tentura_request_state': [
      '$input.expand.items.enum.requirements',
      '$input.requirements_cursor',
      '$input.requirements_limit',
      'outputSchema.properties.requirements',
    ],
  };
  for (final MapEntry(key: name, value: paths) in changes.entries) {
    final expected = jsonDecode(jsonEncode(original[name])) as InventoryJson;
    for (final path in paths) {
      final keys = path.split('.');
      Object? parent = expected;
      for (final key in keys.take(keys.length - 1)) {
        parent = switch (parent) {
          final InventoryJson map => map[key],
          final List<Object?> items => items[int.parse(key)],
          _ => fail('Missing $name.$path'),
        };
      }
      switch (parent) {
        case final InventoryJson map:
          expect(map.remove(keys.last), isNotNull, reason: path);
        case final List<Object?> items:
          expect(items.remove(keys.last), isTrue, reason: path);
        default:
          fail('Missing $name.$path');
      }
    }
    expect(current[name], expected, reason: name);
    restored[name] = original[name];
  }
  return restored;
}

/// Verify live discovery against today's snapshot, then compare the old
/// input/output pairs with the original digest (including retired tools).
Map<String, InventoryJson> historicalSchemaPairs(
  Iterable<String> names,
  InventoryJson frozen,
  Map<Object?, InventoryJson> live,
) {
  final previous = beforeTaxonomyRetirement(frozen);
  expect(live.keys, unorderedEquals(frozen.keys));
  final pairs = <String, InventoryJson>{};
  for (final name in names) {
    final old = previous[name]! as InventoryJson;
    final pair = <String, Object?>{};
    for (final key in ['inputSchema', 'outputSchema']) {
      if (!retiredTaxonomyTools.contains(name)) {
        final schema = frozen[name]! as InventoryJson;
        expect(live[name]![key], isA<InventoryJson>(), reason: name);
        expect(live[name]![key], schema[key], reason: '$name $key');
      }
      pair[key] = old[key];
    }
    pairs[name] = beforeBatonActions(name, pair);
  }
  return pairs;
}

/// Verify the sole reviewed addition to Request close, then return its
/// former schema for comparisons against frozen historical contracts.
InventoryJson beforeCloseConfirmation(InventoryJson tool) {
  const field = 'success_confirmed';
  final input = tool['inputSchema']! as InventoryJson;
  expect(input['required'], isNot(contains(field)));
  final properties = {...input['properties']! as InventoryJson};
  expect(
    properties.remove(field),
    {'type': 'boolean'},
    reason: field,
  );
  return {
    ...tool,
    'inputSchema': {...input, 'properties': properties},
  };
}

// Seed tools whose slugs became optional after the Baton actions, with their
// exact remaining required fields.
const _optionalSlugsRequired = {
  'tentura_invite_seed_prompt_answer': ['operation_id', 'subject_id'],
  'tentura_seed_routing_attestation': ['operation_id', 'person_id'],
};

/// Check the exact reviewed changes since the Baton actions landed (Activity,
/// personal controls, optional seed slugs), then undo them to compare with
/// snapshots from before those actions. Keep every earlier field and legacy call
/// pinned.
InventoryJson beforeBatonActions(String name, Object? tool) {
  if (tool is! InventoryJson) fail('Missing schema for $name');
  if (_optionalSlugsRequired.containsKey(name)) {
    return beforeOptionalSeedSlugs(name, tool);
  }
  final current = _beforePersonalControls(
    name,
    _beforeActivityTargets(name, beforeStatementSearch(name, tool)),
  );
  if (name == 'tentura_request_close') return beforeCloseConfirmation(current);
  if (name != 'tentura_discussion_act') return current;
  if (current case {
    'inputSchema':
        final InventoryJson input && {'properties': final InventoryJson fields},
    'outputSchema':
        final InventoryJson output &&
        {'properties': final InventoryJson results},
  }) {
    const id = {'type': 'string', 'minLength': 1};
    final properties = {...fields};
    expect(properties.remove('reply_to_message_id'), id);
    expect(properties.remove('body'), {'type': 'string', 'maxLength': 4000});
    expect(properties.remove('candidates'), {
      'type': 'array',
      'minItems': 1,
      'maxItems': 12,
      'items': {
        'type': 'object',
        'properties': {
          'user_id': id,
          'tier': {'type': 'integer', 'minimum': 1, 'maximum': 3, 'default': 1},
        },
        'required': ['user_id'],
        'additionalProperties': false,
      },
    });
    final priorResults = {...results};
    expect(priorResults.remove('baton_id'), id);
    if (fields['action']
        case final InventoryJson action &&
            {'enum': final List<Object?> values}) {
      final actions = [...values];
      for (final added in ['baton_create', 'baton_update', 'baton_cancel']) {
        expect(actions.remove(added), isTrue, reason: added);
      }
      properties['action'] = {...action, 'enum': actions};
      return {
        ...current,
        'inputSchema': {...input, 'properties': properties},
        'outputSchema': {...output, 'properties': priorResults},
      };
    }
  }
  fail('Expected the discussion action schemas');
}

/// Verify the reviewed visual choices before comparing older contracts.
InventoryJson _beforeHeroChoices(String name, InventoryJson tool) {
  if (name == 'tentura_post_get') {
    final output = tool['outputSchema'];
    if (output is! InventoryJson) fail('Missing Post schema');
    final required = names(output, 'required').toList();
    expect(required.remove('heroIconId'), isTrue);
    expect(required.remove('heroColorId'), isTrue);
    return {
      ...tool,
      'outputSchema': {...output, 'required': required},
    };
  }
  final editable = switch (name) {
    'tentura_request_draft' ||
    'tentura_request_edit' ||
    'tentura_post_draft' => true,
    'tentura_request_create_child' || 'tentura_post_create_request' => false,
    _ => null,
  };
  if (editable == null) return tool;
  if (tool['inputSchema']
      case final InventoryJson input &&
          {'properties': final InventoryJson fields}) {
    final original = {...fields};
    void check(String field, List<String> options) {
      expect(names(input, 'required'), isNot(contains(field)), reason: name);
      expect(original.remove(field), {
        'type': 'string',
        'enum': [...options, if (editable) 'none'],
      }, reason: name);
    }

    check('hero_icon_id', ['gear', 'sparkle', 'sun', 'heart', 'music']);
    check('hero_color_id', ['blue', 'green', 'orange', 'purple', 'yellow']);
    return {
      ...tool,
      'inputSchema': {...input, 'properties': original},
    };
  }
  fail('Expected the $name input schema');
}

/// The optional inputs and the outputs that search in statements added to the
/// Field search and to the list of possible recipients.
const _statementSearchFields = {
  'tentura_field_search': (
    inputs: <String>{},
    outputs: {'availability', 'emptyReason'},
  ),
  'tentura_request_forward_candidates': (
    inputs: {'suggest', 'query'},
    outputs: {'suggestions'},
  ),
};

/// Take those fields away again, after checking that no input among them is
/// required. A snapshot without them passes through unchanged.
InventoryJson beforeStatementSearch(String name, InventoryJson tool) {
  final added = _statementSearchFields[name];
  if (added == null) return _beforeHeroChoices(name, tool);
  if (tool case {
    'inputSchema': final InventoryJson input,
    'outputSchema': final InventoryJson output,
  }) {
    final required = names(input, 'required');
    expect(required.toSet().intersection(added.inputs), isEmpty, reason: name);
    InventoryJson without(InventoryJson schema, Set<String> fields) {
      final properties = schema['properties'];
      if (properties is! InventoryJson) return schema;
      final kept = {...properties}
        ..removeWhere((field, _) => fields.contains(field));
      return {
        for (final MapEntry(:key, :value) in schema.entries)
          if (key != 'properties')
            key: value
          else if (kept.isNotEmpty)
            key: kept,
      };
    }

    return {
      ...tool,
      'inputSchema': without(input, added.inputs),
      'outputSchema': {
        ...without(output, added.outputs),
        'required': [
          for (final field in names(output, 'required'))
            if (!added.outputs.contains(field)) field,
        ],
      },
    };
  }
  fail('Expected the $name schemas');
}

/// Require slugs again on the two seed tools, after checking their exact
/// remaining required fields. Other tools pass through unchanged.
InventoryJson beforeOptionalSeedSlugs(String name, InventoryJson tool) {
  final required = _optionalSlugsRequired[name];
  if (required == null) return tool;
  final input = tool['inputSchema'];
  if (input is! InventoryJson) fail('Missing input schema for $name');
  expect(input['required'], required, reason: name);
  return {
    ...tool,
    'inputSchema': {
      ...input,
      'required': [...required, 'slugs'],
    },
  };
}

/// Restore the schemas from before a block could cascade and a Post could show
/// the caller's own pin, after checking exactly those two additions.
InventoryJson _beforePersonalControls(String name, InventoryJson tool) {
  final (schema, field, addition) = switch (name) {
    'tentura_block' => (
      'inputSchema',
      'cascade',
      const {
        'type': 'boolean',
        'description':
            'Also block people who joined through this person. '
            'Preview it with tentura_block_preview first.',
      },
    ),
    'tentura_post_get' => (
      'outputSchema',
      'pinnedAt',
      const {
        'type': ['string', 'null'],
      },
    ),
    _ => (null, null, null),
  };
  if (schema == null) return tool;
  if (tool[schema]
      case final InventoryJson current &&
          {
            'properties': final InventoryJson properties,
          }) {
    final original = {...properties};
    expect(original.remove(field), addition, reason: name);
    return {
      ...tool,
      schema: {
        for (final MapEntry(:key, :value) in current.entries)
          if (key != 'properties')
            key: value
          else if (original.isNotEmpty)
            key: original,
      },
    };
  }
  fail('Expected the $name $schema');
}

/// Restore the pre-T01 `tentura_request_state` schemas after checking the
/// additive `activity` section, its paging fields and advertised outputs.
InventoryJson _beforeActivityTargets(String name, InventoryJson tool) {
  if (name != 'tentura_request_state') return tool;
  if (tool case {
    'inputSchema':
        final InventoryJson input && {'properties': final InventoryJson fields},
    'outputSchema':
        final InventoryJson output &&
        {'properties': final InventoryJson results},
  }) {
    const pageLimit = {'type': 'integer', 'minimum': 1, 'maximum': 100};
    final properties = {...fields};
    expect(properties.remove('activity_cursor'), {'type': 'string'});
    expect(properties.remove('activity_limit'), pageLimit);
    if (fields['expand']
        case final InventoryJson expand &&
            {
              'items':
                  final InventoryJson items &&
                  {
                    'enum': final List<Object?> values,
                  },
            }) {
      final sections = [...values];
      expect(sections.remove('activity'), isTrue);
      properties['expand'] = {
        ...expand,
        'items': {...items, 'enum': sections},
      };
      final priorResults = {...results};
      for (final section in [
        'requirements',
        'media',
        'timing',
        'obligations',
        'links',
        'activity',
      ]) {
        expect(
          priorResults.remove(section),
          {'type': 'object'},
          reason: section,
        );
      }
      expect(priorResults.remove('permissions'), {'type': 'array'});
      expect(priorResults, isEmpty);
      return {
        ...tool,
        'inputSchema': {...input, 'properties': properties},
        'outputSchema': {...output}..remove('properties'),
      };
    }
  }
  fail('Expected the Request state schemas');
}

String coverageArtifact(String extension) {
  final file = File('$plans/mcp-coverage.$extension');
  expect(file.existsSync(), isTrue, reason: 'No published ${file.path}');
  return file.readAsStringSync();
}

InventoryJson readInventory() =>
    jsonDecode(coverageArtifact('json')) as InventoryJson;

List<InventoryJson> inventoryRows(InventoryJson inventory) {
  final rows = (inventory['rows']! as List).cast<InventoryJson>();
  expect(rows, isNotEmpty, reason: 'No actions inventoried');
  return rows;
}

List<String> names(InventoryJson row, String key) =>
    (row[key]! as List).cast<String>();

Map<String, int> statusCounts(List<InventoryJson> rows) => {
  for (final status in statuses)
    status: rows.where((row) => row['status'] == status).length,
};

File scratchFile(String name) {
  final dir = Directory.systemTemp.createTempSync('coverage-test-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return File('${dir.path}/$name');
}

Future<ProcessResult> checkCoverage({
  bool staticOnly = false,
  InventoryJson? manifest,
  String? clientLib,
  String? router,
}) async {
  expect(
    File(checker).existsSync(),
    isTrue,
    reason: 'No runnable coverage audit at $checker',
  );
  final copy = manifest == null
      ? null
      : (scratchFile('mcp-coverage.json')
          ..writeAsStringSync(jsonEncode(manifest)));
  final args = [
    if (staticOnly) '--static-only',
    if (copy != null) '--manifest=${copy.path}',
    if (clientLib != null) '--client-lib=$clientLib',
    if (router != null) '--router=$router',
  ];
  if (!staticOnly) {
    return Process.run(Platform.resolvedExecutable, [checker, ...args]);
  }
  final out = StringBuffer();
  final err = StringBuffer();
  final status = await runCoverageAudit(
    args,
    server: Directory.current,
    stdout: out,
    stderr: err,
  );
  return ProcessResult(pid, status, out.toString(), err.toString());
}

void expectRejected(ProcessResult result, String item) {
  final output = '${result.stdout}\n${result.stderr}';
  expect(
    result.exitCode,
    isNot(0),
    reason: 'Accepted omission of $item: $output',
  );
  expect(output, contains(item));
}

/// Why a check of git history cannot run here, or null when it can.
///
/// The Pipeline checks out one commit (actions/checkout, depth 1), so the
/// audit's baseline commit and the inventory's landing commit are absent
/// there. Only a shallow clone under CI skips; a local run with the history
/// stays strict and fails on an unknown baseline.
final String? shallowCiHistorySkip = () {
  if (Platform.environment['CI'] != 'true') return null;
  final shallow = Process.runSync('git', [
    'rev-parse',
    '--is-shallow-repository',
  ], workingDirectory: repoRoot);
  return shallow.exitCode == 0 && '${shallow.stdout}'.trim() == 'true'
      ? 'Shallow CI checkout: no history for the audit baseline commit'
      : null;
}();

/// Commit the audit was taken at, as recorded in the report.
String baselineCommit() {
  final match = RegExp(
    r'baseline[^\n]*?\b([0-9a-f]{7,40})\b',
    caseSensitive: false,
  ).firstMatch(coverageArtifact('md'));
  expect(match, isNotNull, reason: 'Report records no baseline commit');
  final commit = match![1]!;
  final verify = Process.runSync('git', [
    'rev-parse',
    '--verify',
    '$commit^{commit}',
  ], workingDirectory: repoRoot);
  expect(verify.exitCode, 0, reason: 'Unknown baseline commit $commit');
  return commit;
}

/// Files changed under [paths] between the baseline and the working tree
/// (HEAD plus any uncommitted edits).
List<String> changedSinceBaseline(List<String> paths) {
  final baseline = baselineCommit();
  final diff = Process.runSync('git', [
    'diff',
    '--name-only',
    baseline,
    '--',
    ...paths,
  ], workingDirectory: repoRoot);
  expect(diff.exitCode, 0, reason: '${diff.stderr}');
  final untracked = Process.runSync('git', [
    'ls-files',
    '--others',
    '--exclude-standard',
    '--',
    ...paths,
  ], workingDirectory: repoRoot);
  expect(untracked.exitCode, 0, reason: '${untracked.stderr}');
  return '${diff.stdout}\n${untracked.stdout}'
      .split('\n')
      .where((line) => line.trim().isNotEmpty)
      .toList();
}

const surfaces = {'GraphQL', 'non-GQL', 'REST/media', 'MCP-only'};

/// Text fields every row must carry, plus the ones its surface and status
/// make mandatory.
List<String> requiredTextFields(InventoryJson row) => [
  'id',
  'action',
  'surface',
  'status',
  'uiEntry',
  'transport',
  'liveHandler',
  'authorization',
  'inputSchema',
  'outputSchema',
  'testPath',
  if (row['surface'] == 'GraphQL') 'operation',
  if (row['surface'] == 'REST/media') 'route',
  if (row['status'] == 'excluded') 'exclusion',
  if (row['status'] == 'missing' || row['status'] == 'partial') 'owner',
];

/// List fields every row must carry: tool names and the grants that see them.
const requiredListFields = ['tools', 'visibleUnder'];

// Action and restriction descriptors live in docs/plans/mcp-coverage.json
// beside the rows, so the audit, the tests and the guides read one source:
//
//   "reasonCodes":  ["confirmation_required", ...]  closed set of refusal codes
//   "restrictions": ["scope", "confirmation", ...]   closed set of restrictions
//   "actions": {
//     "<production tool>": {
//       "kind": "read" | "private" | "destructive" | "outward",
//       "scopes": [<grant scopes from "grants">],
//       "restrictions": [<names from "restrictions">],
//       "reasonCodes": [<codes from "reasonCodes">]
//     }
//   }
//
// A restriction names a guard the shared call path enforces before an
// effect: the grant scope, confirmation, the outward budget, recipient
// admission or operation replay.

/// Action kinds a production tool may declare. Each matches one combination
/// of the MCP annotations advertised in tools/list.
const actionKinds = {'read', 'private', 'destructive', 'outward'};

/// Restrictions the shared tool-call path enforces, whichever tool is called.
/// The documented "restrictions" set must hold at least these.
const sharedRestrictions = {
  'scope',
  'confirmation',
  'outward_budget',
  'replay',
};

/// The refusal codes the shared MCP tool-call path itself returns, whichever
/// tool is called.
const toolCallReasonCodes = {
  'confirmation_required',
  'confirmation_refused',
  'operation_id_reused',
  'operation_in_progress',
  'rate_limited',
  'credential_conflict',
  'invalid_withdraw_reason',
};

/// The action kind implied by a tool's annotations.
String actionKindFor({
  required bool readOnlyHint,
  required bool openWorldHint,
  required bool destructiveHint,
}) {
  if (readOnlyHint) return 'read';
  if (destructiveHint) return 'destructive';
  if (openWorldHint) return 'outward';
  return 'private';
}

/// One bounded descriptor per production tool, keyed by tool name.
Map<String, InventoryJson> actionDescriptors(InventoryJson inventory) {
  final actions = inventory['actions'];
  expect(
    actions,
    isA<Map<String, Object?>>(),
    reason:
        'mcp-coverage.json has no "actions" object mapping each production '
        'tool to its action descriptor',
  );
  return (actions! as Map<String, Object?>).map(
    (name, descriptor) => MapEntry(name, descriptor! as InventoryJson),
  );
}

Set<String> _documentedSet(InventoryJson inventory, String key) {
  final values = inventory[key];
  expect(
    values,
    isA<List<Object?>>(),
    reason: 'mcp-coverage.json has no "$key" list',
  );
  return (values! as List<Object?>).cast<String>().toSet();
}

/// The documented closed set of refusal reason codes.
Set<String> documentedReasonCodes(InventoryJson inventory) =>
    _documentedSet(inventory, 'reasonCodes');

/// The documented closed set of restriction names.
Set<String> documentedRestrictions(InventoryJson inventory) =>
    _documentedSet(inventory, 'restrictions');

/// The grant scopes the inventory knows.
Set<String> inventoryGrants(InventoryJson inventory) =>
    _documentedSet(inventory, 'grants');
