import 'package:logging/logging.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/constellation/field_arrangement.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/domain/use_case/field_arrange_case.dart';

import 'mcp_registry.dart';
import 'mcp_tool_call.dart';

const _arrange = 'tentura_field_arrange';
const _restore = 'tentura_field_restore';
const _favourite = 'tentura_field_favourite_restore';
const _place = 'tentura_field_anchors_apply';
const _axis = {
  'type': 'number',
  'minimum': kConstellationCoordinateMinUnits,
  'maximum': kConstellationCoordinateMaxUnits,
};
const _positions = {
  'type': 'object',
  'additionalProperties': {
    'type': 'object',
    'properties': {'xUnits': _axis, 'yUnits': _axis},
    'required': ['xUnits', 'yUnits'],
    'additionalProperties': false,
  },
};
const _string = {'type': 'string'};
const _snapshot = {'snapshot_id': _string};

Map<String, McpPrincipalTool> mcpFieldWrites(
  FieldArrangeCase field,
  AgentOperationPort operations,
) => {
  _arrange: (
    title:
        'Preview Field groups or apply a preview token and save an undo snapshot',
    requiredScopes: const ['field.write'],
    readOnlyHint: false,
    openWorldHint: false,
    destructiveHint: false,
    inputSchema: const {
      'type': 'object',
      'properties': {
        'operation_id': _string,
        'preview_token': _string,
        'mode': {
          'enum': ['by_tags', 'gather'],
          'default': 'by_tags',
        },
        'scope': {
          'enum': ['unpinned_only', 'all'],
          'default': 'unpinned_only',
        },
        'groups': {
          'type': 'array',
          'minItems': 1,
          'items': {
            'type': 'object',
            'properties': {
              'tagId': _string,
              'personIds': {'type': 'array', 'items': _string, 'minItems': 1},
            },
            'oneOf': [
              {
                'required': ['tagId'],
              },
              {
                'required': ['personIds'],
              },
            ],
            'additionalProperties': false,
          },
        },
      },
      'oneOf': [
        {
          'required': ['groups'],
        },
        {
          'required': ['operation_id', 'preview_token'],
        },
      ],
      'additionalProperties': false,
    },
    outputSchema: const {
      'type': 'object',
      'properties': {
        ..._snapshot,
        'preview_token': _string,
        'summary': {'type': 'object'},
        'positions': {'type': 'object'},
      },
    },
    invoke: (agent, args) async {
      final owner = agent.user.id;
      if (args.containsKey('preview_token')) {
        return _write(
          operations,
          agent.principal.grantId,
          _arrange,
          args,
          'preview_token',
          (token, complete) => field.apply(
            viewerId: owner,
            previewToken: token,
            complete: complete,
          ),
        );
      }
      final groups = args['groups'];
      final mode = args['mode'] ?? 'by_tags';
      final scope = args['scope'] ?? 'unpinned_only';
      if (groups is! List<Object?> ||
          mode is! String ||
          scope is! String ||
          !args.keys.every(const {'groups', 'mode', 'scope'}.contains)) {
        throw const FormatException('Expected Field groups, mode and scope');
      }
      final FieldPreview preview;
      try {
        preview = await field.preview(
          viewerId: owner,
          groups: [for (final group in groups) _group(group)],
          mode: mode,
          scope: scope,
        );
      } on FieldInvalidNodes catch (error) {
        throw _notOnField(error);
      }
      return {
        'preview_token': preview.previewToken,
        'positions': preview.positions.map((id, p) => MapEntry(id, _point(p))),
        'summary': {
          'groups': [
            for (final g in preview.groups)
              {
                'tagId': ?g.tagId,
                'centre': _point(g.centre),
                'count': g.count,
              },
          ],
          'pinsThatWouldMove': preview.pinsThatWouldMove,
          'pinIdsThatWouldMove': preview.pinIdsThatWouldMove,
          'overPopulation': preview.overPopulation,
          'renderLimit':
              'The client draws at most 120 peers, or 400 with semantic zoom.',
        },
      };
    },
  ),
  for (final (name, action) in [
    ('tentura_field_pin', FieldAction.pin),
    ('tentura_field_unpin', FieldAction.unpin),
    (_place, FieldAction.pin),
  ])
    name: (
      title: action == FieldAction.pin
          ? 'Preview or apply pins at current or specified Field positions by node ID'
          : 'Preview or apply releasing Field pins by node ID',
      requiredScopes: const ['field.write'],
      readOnlyHint: false,
      openWorldHint: false,
      destructiveHint: false,
      inputSchema: {
        'type': 'object',
        'properties': {
          if (name != _place)
            'ids': const {
              'type': 'array',
              'minItems': 1,
              'maxItems': kConstellationAnchorBatchCap,
              'items': _string,
              'uniqueItems': true,
            },
          if (action == FieldAction.pin) 'positions': _positions,
          'operation_id': _string,
          'preview_token': _string,
        },
        'oneOf': [
          {
            'required': [if (name == _place) 'positions' else 'ids'],
          },
          {
            'required': ['operation_id', 'preview_token'],
          },
        ],
        'additionalProperties': false,
      },
      outputSchema: const {
        'type': 'object',
        'properties': {
          ..._snapshot,
          'revision': _string,
          'preview_token': _string,
          'positions': _positions,
        },
      },
      invoke: (agent, args) async {
        final owner = agent.user.id;
        Future<Map<String, Object?>> commit({
          Future<String> Function()? prepare,
        }) => _write(
          operations,
          agent.principal.grantId,
          name,
          args,
          'preview_token',
          (token, complete) => field.applyPins(
            viewerId: owner,
            action: action,
            previewToken: token,
            complete: complete,
          ),
          prepare: prepare,
        );
        if (args.containsKey('preview_token')) return commit();
        final input = args['positions'];
        final rawIds = name == _place && input is Map<String, Object?>
            ? input.keys.toList()
            : args['ids'];
        if (rawIds is! List<Object?> ||
            rawIds.isEmpty ||
            !args.keys.every(
              (name == _place
                      ? const {'positions', 'operation_id'}
                      : const {'ids', 'positions'})
                  .contains,
            ) ||
            (action == FieldAction.unpin && args.containsKey('positions'))) {
          throw const FormatException('Expected Field node IDs');
        }
        if (rawIds.length > kConstellationAnchorBatchCap) {
          throw const McpPrivateWriteRefusal({
            'code': 'too_many_ids',
            'limit': kConstellationAnchorBatchCap,
          });
        }
        final ids = rawIds.whereType<String>().toSet();
        if (ids.length != rawIds.length || ids.contains('')) {
          throw const FormatException('Expected distinct Field node IDs');
        }
        final positions = <String, ConstellationPoint>{};
        if (args.containsKey('positions')) {
          final points = args['positions'];
          if (points is! Map<String, Object?> ||
              !ids.containsAll(points.keys)) {
            throw const FormatException(
              'Expected positions keyed by selected ID',
            );
          }
          for (final MapEntry(:key, :value) in points.entries) {
            if (value case {'xUnits': final num x, 'yUnits': final num y}
                when value.length == 2 &&
                    ConstellationAnchorPosition.isFiniteV1Axis(x.toDouble()) &&
                    ConstellationAnchorPosition.isFiniteV1Axis(y.toDouble())) {
              positions[key] = (x: x.toDouble(), y: y.toDouble());
            } else {
              throw const FormatException('Invalid Field coordinates');
            }
          }
        }
        Future<({FieldPoints positions, String previewToken})> preview() =>
            field.previewPins(
              viewerId: owner,
              ids: ids,
              positions: positions,
              action: action,
            );
        if (name == _place && args.containsKey('operation_id')) {
          // Resolve the current positions only after claiming this operation.
          // A replay must not re-plan against a changed Field.
          return commit(prepare: () async => (await preview()).previewToken);
        }
        try {
          final plan = await preview();
          return {
            'preview_token': plan.previewToken,
            if (action == FieldAction.pin)
              'positions': plan.positions.map(
                (id, p) => MapEntry(id, _point(p)),
              ),
          };
        } on FieldInvalidNodes catch (error) {
          if (name == _place) {
            throw const McpPrivateWriteRefusal({'code': 'person_unavailable'});
          }
          throw _notOnField(error);
        }
      },
    ),
  for (final name in [_restore, _favourite])
    name: (
      title: name == _restore
          ? 'Restore a Field snapshot, overwriting later manual moves'
          : 'Restore this layout and make it my favourite',
      requiredScopes: const ['field.write'],
      readOnlyHint: false,
      openWorldHint: false,
      destructiveHint: false,
      inputSchema: const {
        'type': 'object',
        'properties': {'operation_id': _string, ..._snapshot},
        'required': ['operation_id', 'snapshot_id'],
        'additionalProperties': false,
      },
      outputSchema: const {
        'type': 'object',
        'properties': {
          ..._snapshot,
          'skipped': {
            'type': 'array',
            'items': {'type': 'object'},
          },
        },
        'required': ['snapshot_id'],
      },
      invoke: (agent, args) => _write(
        operations,
        agent.principal.grantId,
        name,
        args,
        'snapshot_id',
        (id, complete) => field.restore(
          viewerId: agent.user.id,
          snapshotId: id,
          favourite: name == _favourite,
          complete: (snapshot, skipped) => complete(snapshot, null, skipped),
        ),
      ),
    ),
};

McpPrivateWriteRefusal _notOnField(FieldInvalidNodes error) =>
    McpPrivateWriteRefusal({'code': 'not_on_field', 'rejectedIds': error.ids});

Map<String, double> _point(ConstellationPoint p) => {
  'xUnits': p.x,
  'yUnits': p.y,
};

FieldGroup _group(Object? group) {
  if (group is Map<String, Object?> && group.length == 1) {
    if (group case {'tagId': final String tag}) {
      return (tagId: tag, personIds: null);
    }
    if (group case {'personIds': final List<Object?> ids}) {
      final people = ids.whereType<String>().toList();
      if (people.length == ids.length) return (tagId: null, personIds: people);
    }
  }
  throw const FormatException('Expected a tagId or personIds');
}

Future<Map<String, Object?>> _write(
  AgentOperationPort operations,
  String grantId,
  String tool,
  Map<String, Object?> args,
  String field,
  Future<AgentOperationResult> Function(
    String,
    Future<AgentOperationResult> Function(String, [String?, List<String>?]),
  )
  commit, {
  Future<String> Function()? prepare,
}) async {
  final operation = args['operation_id'];
  final resolveInput =
      prepare ??
      switch (args[field]) {
        final String token when token.isNotEmpty => () async => token,
        _ => throw FormatException('Expected $field'),
      };
  if (operation is! String || args.length != 2) {
    throw FormatException('Expected operation_id and $field');
  }
  final key = AgentOperationKey(
    grantId: grantId,
    tool: tool,
    operationId: operation,
  );
  Future<AgentOperationResult> write(AgentOperationAcquired claim) async {
    try {
      return await commit(await resolveInput(), (
        snapshot, [
        revision,
        skipped,
      ]) async {
        final result = AgentOperationResult({
          'snapshot_id': snapshot,
          'revision': ?revision,
          'skipped_ids': ?skipped,
        });
        await operations.complete(key, claim.fence, result);
        return result;
      });
    } on AgentOperationStaleFence {
      rethrow;
    } on Exception catch (error, stack) {
      if (error is FieldInvalidNodes && tool == _place) {
        await operations.withdraw(key, claim.fence);
        throw const McpPrivateWriteRefusal({'code': 'person_unavailable'});
      }
      if (error case PeopleTagsException(
        peopleTagsCode: PeopleTagsExceptionCode.snapshotNotFound,
      )) {
        // Another owner's snapshot and a missing ID are refused alike, and
        // leave no operation behind.
        await operations.withdraw(key, claim.fence);
        throw const McpPrivateWriteRefusal({'code': 'snapshot_not_found'});
      }
      // The write and its fenced completion roll back together.
      await operations.releaseForRetry(key, claim.fence);
      switch (error) {
        case FieldConflict(:final changedNodes):
          throw McpPrivateWriteRefusal({
            'code': 'conflict',
            'changedNodes': changedNodes,
          });
        case ExceptionBase():
          throw McpPrivateWriteRefusal(error.toMap);
        case FormatException():
          rethrow;
        default:
          Logger('McpFieldWrites').severe('$tool failed', error, stack);
          throw const McpPrivateWriteRefusal({'code': 'layout_write_failed'});
      }
    }
  }

  try {
    final result = await runMcpPrivateWrite(
      operations,
      key,
      args,
      write,
      completesInTransaction: true,
    );
    final fields = {...result.fields};
    final skipped = fields.remove('skipped_ids');
    return {
      ...fields,
      if (skipped is List<Object?>)
        'skipped': [
          for (final id in skipped) {'targetId': id, 'reason': 'not_on_field'},
        ],
    };
  } on AgentOperationStaleFence catch (error) {
    throw McpPrivateWriteRefusal({'code': error.code});
  }
}
