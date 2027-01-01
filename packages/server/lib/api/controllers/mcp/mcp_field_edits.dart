import 'package:uuid/uuid.dart';

import 'package:tentura_server/consts/people_tag_consts.dart';
import 'package:tentura_server/domain/entity/field_hidden_item.dart';
import 'package:tentura_server/domain/entity/person_tag.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/use_case/constellation_anchor_case.dart';
import 'package:tentura_server/domain/use_case/constellation_layout_snapshot_case.dart';
import 'package:tentura_server/domain/use_case/constellation_new_people_case.dart';
import 'package:tentura_server/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura_server/domain/use_case/field_visibility_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

typedef _Json = Map<String, Object?>;
const _text = {'type': 'string', 'minLength': 1};
const _integer = {'type': 'integer'};
const _tag = {'tag_id': _text};
const _appearance = {
  'name': _text,
  'glyph': _text,
  'color': {'type': 'integer', 'minimum': 0, 'maximum': kPersonTagColors - 1},
};
const _member = {
  'tagId': _text,
  'personId': _text,
  'op': {
    'enum': ['add', 'remove', 'keep'],
  },
  'source': {'type': 'integer', 'minimum': 0, 'maximum': kPersonTagMaxSource},
};

extension on _Json {
  T value<T>(String key) {
    final input = this[key];
    if (input is T && (input is! String || input.isNotEmpty)) return input;
    throw FormatException('Invalid $key');
  }

  T? optional<T>(String key) => containsKey(key) ? value<T>(key) : null;
}

/// Private Field edits join the domain owner's transaction so that even a
/// non-idempotent edit (e.g. a suggestion skip) commits with its replay record.
Map<String, McpPrincipalTool> mcpFieldEdits({
  required AgentOperationPort operations,
  required OwnerGraphTransactionPort ownerGraph,
  required ConstellationAnchorCase anchors,
  required ConstellationLayoutSnapshotCase snapshots,
  required ConstellationTagMagnetCase magnets,
  required ConstellationNewPeopleCase newcomers,
  required FieldVisibilityCase visibility,
  required PeopleTagsCase tags,
  required Future<PersonTagSnapshot?> Function(String, String) deletedTag,
}) {
  final tools = <String, McpPrincipalTool>{};
  void edit(
    String name,
    String title,
    _Json properties,
    Future<_Json> Function(String owner, String op, _Json args) apply, {
    List<String>? requiredFields,
    _Json output = const {},
  }) {
    final required = requiredFields ?? properties.keys.toList();
    tools[name] = (
      title: title,
      requiredScopes: [
        if (name.startsWith('tentura_field_'))
          'field.write'
        else
          'people.write',
      ],
      readOnlyHint: false,
      openWorldHint: false,
      destructiveHint: false,
      inputSchema: {
        'type': 'object',
        'properties': {'operation_id': _text, ...properties},
        'required': ['operation_id', ...required],
        'additionalProperties': false,
      },
      outputSchema: {
        'type': 'object',
        'properties': output,
        'required': output.keys.toList(),
      },
      invoke: (agent, args) async {
        if (!args.keys.every(
              (k) => k == 'operation_id' || properties.containsKey(k),
            ) ||
            !required.every(args.containsKey)) {
          throw const FormatException('Invalid edit arguments');
        }
        final owner = agent.user.id;
        final key = AgentOperationKey(
          grantId: agent.principal.grantId,
          tool: name,
          operationId: args.value<String>('operation_id'),
        );
        try {
          final result = await runMcpPrivateWrite(operations, key, args, (
            claim,
          ) async {
            try {
              return await ownerGraph.runRepeatableRead(owner, owner, (
                _,
              ) async {
                final result = AgentOperationResult(
                  await apply(owner, const Uuid().v4(), args),
                );
                await operations.complete(key, claim.fence, result);
                return result;
              });
            } on AgentOperationStaleFence {
              rethrow;
            } on Exception catch (error) {
              if (error is ExceptionBase || error is FormatException) {
                await operations.withdraw(key, claim.fence);
              } else {
                await operations.releaseForRetry(key, claim.fence);
              }
              rethrow;
            }
          }, completesInTransaction: true);
          return result.fields;
        } on AgentOperationStaleFence catch (error) {
          throw McpPrivateWriteRefusal({'code': error.code});
        } on PeopleTagsException catch (error) {
          throw McpPrivateWriteRefusal({'code': error.peopleTagsCode.name});
        } on ExceptionBase {
          throw const McpPrivateWriteRefusal({'code': 'not_found'});
        }
      },
    );
  }

  edit(
    'tentura_field_anchors_reset',
    'Clear my Field pins and keep a history snapshot',
    const {},
    (owner, op, args) async {
      final reset = await anchors.reset(
        viewerId: owner,
        clientOpId: op,
        saveHistory: true,
      );
      return {
        'revision': reset.afterRevision.toDecimalString(),
        'cleared_count': reset.clearedCount,
      };
    },
    output: const {'revision': _text, 'cleared_count': _integer},
  );
  edit(
    'tentura_field_snapshot_save',
    'Save my Field layout as favourite (0) or history (1)',
    const {'kind': _integer, 'reason': _integer},
    (owner, op, args) async {
      final saved = await snapshots.save(
        viewerId: owner,
        kind: args.value<int>('kind'),
        reason: args.value<int>('reason'),
        clientOpId: op,
      );
      return {'snapshot_id': saved.id};
    },
    output: const {'snapshot_id': _text},
  );
  edit(
    'tentura_field_tag_magnet_upsert',
    'Set the position of my tag magnet',
    const {
      ..._tag,
      'x_units': {'type': 'number'},
      'y_units': {'type': 'number'},
    },
    (owner, op, args) async {
      final magnet = await magnets.upsert(
        viewerId: owner,
        tagId: args.value<String>('tag_id'),
        xUnits: args.value<num>('x_units').toDouble(),
        yUnits: args.value<num>('y_units').toDouble(),
        clientOpId: op,
      );
      return {'tag_id': magnet.tagId};
    },
    output: _tag,
  );
  edit('tentura_field_tag_magnet_remove', 'Remove my tag magnet', _tag, (
    owner,
    op,
    args,
  ) async {
    await magnets.remove(
      viewerId: owner,
      tagId: args.value<String>('tag_id'),
      clientOpId: op,
    );
    return {};
  });
  for (final hidden in [true, false]) {
    final verb = hidden ? 'hide' : 'unhide';
    edit(
      'tentura_field_$verb',
      'Field: $verb a Request (0), Chat (1) or person (2)',
      {
        'target_kind': _integer,
        'target_id': _text,
        if (hidden)
          'duration': {
            'type': 'string',
            'enum': [
              for (final term in FieldHideDuration.values) term.wireName,
            ],
          },
      },
      (owner, op, args) async {
        await visibility.setHidden(
          viewerId: owner,
          targetKind: FieldTargetKind.parse(args.value<int>('target_kind')),
          targetId: args.value<String>('target_id'),
          hidden: hidden,
          duration: FieldHideDuration.parse(args.optional<String>('duration')),
        );
        return {};
      },
      requiredFields: const ['target_kind', 'target_id'],
    );
  }
  edit(
    'tentura_field_acknowledge_new',
    'Clear new marks for these Field peers',
    const {
      'peer_ids': {'type': 'array', 'items': _text, 'minItems': 1},
    },
    (owner, op, args) async {
      final ids = args.value<List<Object?>>('peer_ids');
      if (ids.isEmpty || !ids.every((id) => id is String && id.isNotEmpty)) {
        throw const FormatException('Expected peer IDs');
      }
      await newcomers.acknowledge(
        viewerId: owner,
        peerIds: ids.whereType<String>().toList(),
      );
      return {};
    },
  );
  edit(
    'tentura_person_tag_create',
    'Create my private tag',
    const {..._appearance, 'from_auto_kind': _integer, 'from_beacon_id': _text},
    (owner, op, args) async {
      final tag = await tags.create(
        ownerId: owner,
        clientOpId: op,
        name: args.value<String>('name'),
        glyph: args.optional<String>('glyph'),
        color: args.optional<int>('color'),
        fromAutoKind: args.optional<int>('from_auto_kind'),
        fromBeaconId: args.optional<String>('from_beacon_id'),
      );
      return {'tag_id': tag.id};
    },
    requiredFields: const ['name'],
    output: _tag,
  );
  edit(
    'tentura_person_tag_update',
    'Change my tag name, appearance or order',
    const {..._tag, ..._appearance, 'ord': _integer},
    (owner, op, args) async {
      final tag = await tags.update(
        ownerId: owner,
        clientOpId: op,
        id: args.value<String>('tag_id'),
        name: args.optional<String>('name'),
        glyph: args.optional<String>('glyph'),
        color: args.optional<int>('color'),
        ord: args.optional<int>('ord'),
      );
      return {'tag_id': tag.id};
    },
    requiredFields: const ['tag_id'],
    output: _tag,
  );
  edit(
    'tentura_person_tag_delete',
    'Delete my private tag and its memberships',
    _tag,
    (owner, op, args) async {
      final removed = await tags.delete(
        ownerId: owner,
        id: args.value<String>('tag_id'),
        clientOpId: op,
      );
      return {'tag_id': removed.tag.id};
    },
    output: _tag,
  );
  edit(
    'tentura_person_tag_restore',
    'Restore my deleted tag and surviving memberships',
    _tag,
    (owner, op, args) async {
      final snapshot = await deletedTag(owner, args.value<String>('tag_id'));
      if (snapshot == null) {
        throw PeopleTagsException(
          peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
        );
      }
      final restored = await tags.restore(
        ownerId: owner,
        snapshot: snapshot,
        clientOpId: op,
      );
      return {'tag_id': restored.id};
    },
    output: _tag,
  );
  edit(
    'tentura_person_tag_members_apply',
    'Add, remove or keep private tag memberships with their source',
    {
      'ops': {
        'type': 'array',
        'minItems': 1,
        'maxItems': kPersonTagMaxOpsPerCall,
        'items': {
          'type': 'object',
          'properties': _member,
          'required': _member.keys.toList(),
          'additionalProperties': false,
        },
      },
    },
    (owner, op, args) async {
      final ops = args.value<List<Object?>>('ops');
      if (ops.isEmpty ||
          !ops.every(
            (row) =>
                row is _Json &&
                row.length == _member.length &&
                row['tagId'] is String &&
                row['personId'] is String &&
                row['op'] is String &&
                row['source'] is int,
          )) {
        throw const FormatException('Expected membership changes');
      }
      await tags.applyMembers(
        ownerId: owner,
        clientOpId: op,
        ops: ops.whereType<_Json>().toList(),
      );
      return {};
    },
  );
  edit(
    'tentura_person_tag_suggestion_record',
    'Record a tag suggestion decision',
    const {
      'outcome': {
        'enum': ['accepted', 'skipped', 'disabled', 'enabled'],
      },
    },
    (owner, op, args) async {
      await tags.recordSuggestion(
        ownerId: owner,
        outcome: args.value<String>('outcome'),
        clientOpId: op,
      );
      return {};
    },
  );
  edit(
    'tentura_person_auto_tag_pref_set',
    'Choose whether an automatic tag appears in filters',
    const {
      'kind': _integer,
      'show_in_filters': {'type': 'boolean'},
    },
    (owner, op, args) async {
      await tags.setAutoTagPref(
        ownerId: owner,
        kind: args.value<int>('kind'),
        showInFilters: args.value<bool>('show_in_filters'),
      );
      return {};
    },
  );
  return tools;
}
