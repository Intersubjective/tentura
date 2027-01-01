import 'package:uuid/uuid.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_activity_port.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/people_tags_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_operation_undo_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/constellation_layout_snapshot_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';

import 'gql_nodel_base.dart';
import 'input/_input_types.dart';

final _effect = GraphQLObjectType('AgentOperationEffect', null)
  ..fields.addAll([
    field('entityId', graphQLString.nonNullable()),
    field('name', graphQLString),
    field('removed', graphQLBoolean.nonNullable()),
  ]);

final _operation = GraphQLObjectType('AgentOperation', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('operationId', graphQLString.nonNullable()),
    field('tool', graphQLString.nonNullable()),
    field('createdAt', graphQLString.nonNullable()),
    field('undoable', graphQLBoolean.nonNullable()),
    field('undone', graphQLBoolean.nonNullable()),
    field('effects', GraphQLListType(_effect.nonNullable()).nonNullable()),
  ]);

final _page = GraphQLObjectType('AgentOperationPage', null)
  ..fields.addAll([
    field('items', GraphQLListType(_operation.nonNullable()).nonNullable()),
    field('nextCursor', graphQLString),
  ]);

final class AgentActivityFields extends GqlNodeBase {
  const AgentActivityFields();

  static final _confirmTrustLoss = InputFieldBool(
    fieldName: 'confirmTrustLoss',
  );
  static final _id = InputFieldString(fieldName: 'id');
  static final _grant = InputFieldString(fieldName: 'grantId');
  static final _cursor = InputFieldString(fieldName: 'cursor');

  static String _uuid(String id) {
    if (!Uuid.isValidUUID(fromString: id)) throw IdWrongException(id: id);
    return id;
  }

  GraphQLObjectField<dynamic, dynamic> get list => GraphQLObjectField(
    'agentOperations',
    _page.nonNullable(),
    arguments: [_grant.field, _cursor.fieldNullable],
    resolve: (_, args) async {
      final owner = getCredentials(args).sub;
      final cursor = _cursor.fromArgs(args);
      final page = await GetIt.I<AgentActivityPort>().list(
        owner,
        _uuid(_grant.fromArgsNonNullable(args)),
        cursor == null ? null : _uuid(cursor),
      );
      return {
        'items': [
          for (final item in page.items)
            {
              'id': item.id,
              'operationId': item.operationId,
              'tool': item.tool,
              'createdAt': item.createdAt,
              'undoable': item.undo != null,
              'undone': item.undone,
              'effects': [
                for (final effect in item.effects)
                  {
                    'entityId': effect.entityId,
                    'name': effect.name,
                    'removed': effect.removed,
                  },
              ],
            },
        ],
        'nextCursor': page.nextCursor,
      };
    },
  );

  GraphQLObjectField<dynamic, dynamic> get undo => GraphQLObjectField(
    'agentOperationUndo',
    graphQLBoolean.nonNullable(),
    arguments: [_id.field, _confirmTrustLoss.fieldNullable],
    resolve: (_, args) =>
        AgentOperationUndoCase(
          GetIt.I<AgentActivityPort>(),
          GetIt.I<OwnerGraphTransactionPort>(),
          GetIt.I<ConstellationLayoutSnapshotCase>(),
          GetIt.I<PeopleTagsCase>(),
          GetIt.I<ScopedPeopleTagsRepositoryPort>(),
          GetIt.I<BeaconCase>(),
          GetIt.I<ForwardCase>(),
          GetIt.I<UserTrustEdgeCase>(),
        ).undo(
          getCredentials(args).sub,
          _uuid(_id.fromArgsNonNullable(args)),
          confirmTrustLoss: _confirmTrustLoss.fromArgs(args) ?? false,
        ),
  );
}
