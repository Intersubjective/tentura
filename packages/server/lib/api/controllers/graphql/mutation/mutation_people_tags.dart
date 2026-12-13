import 'package:tentura_server/domain/entity/person_tag.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/people_tags_repository_port.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

final class MutationPeopleTags extends GqlNodeBase {
  MutationPeopleTags({PeopleTagsCase? useCase})
    : _case = useCase ?? GetIt.I<PeopleTagsCase>();

  final PeopleTagsCase _case;

  static final _id = InputFieldString(fieldName: 'id');
  static final _name = InputFieldString(fieldName: 'name');
  static final _glyph = InputFieldString(fieldName: 'glyph');
  static final _color = InputFieldInt(fieldName: 'color');
  static final _ord = InputFieldInt(fieldName: 'ord');
  static final _kind = InputFieldInt(fieldName: 'kind');
  static final _fromAutoKind = InputFieldInt(fieldName: 'fromAutoKind');
  static final _fromBeaconId = InputFieldString(fieldName: 'fromBeaconId');
  static final _showInFilters = InputFieldBool(fieldName: 'showInFilters');
  static final _outcome = InputFieldString(fieldName: 'outcome');
  static final _undoHandle = InputFieldString(fieldName: 'undoHandle');
  static final _clientOpId = InputFieldString(fieldName: 'clientOpId');

  static final _ops = GraphQLFieldInput(
    'ops',
    _PersonTagMemberOpListType().nonNullable(),
  );

  static final _snapshot = GraphQLFieldInput(
    'snapshot',
    gqlInputPersonTagSnapshot,
    defaultsToNull: true,
  );

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    personTagCreate,
    personTagUpdate,
    personTagDelete,
    personTagRestore,
    personTagMembersApply,
    personAutoTagPrefSet,
    personTagSuggestionRecord,
  ];

  GraphQLObjectField<dynamic, dynamic> get personTagCreate =>
      GraphQLObjectField(
        'personTagCreate',
        gqlTypePersonTag.nonNullable(),
        arguments: [
          _name.field,
          _glyph.fieldNullable,
          _color.fieldNullable,
          _fromAutoKind.fieldNullable,
          _fromBeaconId.fieldNullable,
          _clientOpId.field,
        ],
        resolve: (_, args) async => (await _case.create(
          ownerId: getCredentials(args).sub,
          name: _name.fromArgsNonNullable(args),
          glyph: _glyph.fromArgs(args),
          color: _color.fromArgs(args),
          fromAutoKind: _fromAutoKind.fromArgs(args),
          fromBeaconId: _fromBeaconId.fromArgs(args),
          clientOpId: _clientOpId.fromArgsNonNullable(args),
        )).toGraphQL(),
      );

  GraphQLObjectField<dynamic, dynamic> get personTagUpdate =>
      GraphQLObjectField(
        'personTagUpdate',
        gqlTypePersonTag.nonNullable(),
        arguments: [
          _id.field,
          _name.fieldNullable,
          _glyph.fieldNullable,
          _color.fieldNullable,
          _ord.fieldNullable,
          _clientOpId.field,
        ],
        resolve: (_, args) async => (await _case.update(
          ownerId: getCredentials(args).sub,
          id: _id.fromArgsNonNullable(args),
          name: _name.fromArgs(args),
          glyph: _glyph.fromArgs(args),
          color: _color.fromArgs(args),
          ord: _ord.fromArgs(args),
          clientOpId: _clientOpId.fromArgsNonNullable(args),
        )).toGraphQL(),
      );

  GraphQLObjectField<dynamic, dynamic> get personTagDelete =>
      GraphQLObjectField(
        'personTagDelete',
        gqlTypePersonTagSnapshot.nonNullable(),
        arguments: [_id.field, _clientOpId.field],
        resolve: (_, args) async => (await _case.delete(
          ownerId: getCredentials(args).sub,
          id: _id.fromArgsNonNullable(args),
          clientOpId: _clientOpId.fromArgsNonNullable(args),
        )).toGraphQL(),
      );

  GraphQLObjectField<dynamic, dynamic> get personTagRestore =>
      GraphQLObjectField(
        'personTagRestore',
        gqlTypePersonTag.nonNullable(),
        arguments: [_snapshot, _undoHandle.fieldNullable, _clientOpId.field],
        resolve: (_, args) async {
          final owner = getCredentials(args).sub;
          final op = _clientOpId.fromArgsNonNullable(args);
          final snapshot = args[_snapshot.name];
          final handle = _undoHandle.fromArgs(args);
          if ((snapshot == null) == (handle == null)) {
            throw PeopleTagsException(
              peopleTagsCode: PeopleTagsExceptionCode.invalidTag,
            );
          }
          final tag = handle != null
              ? await _case.restoreByHandle(
                  repository: GetIt.I<ScopedPeopleTagsRepositoryPort>(),
                  ownerId: owner,
                  handle: handle,
                  clientOpId: op,
                )
              : await _case.restore(
                  ownerId: owner,
                  snapshot: PersonTagSnapshot.fromJson(snapshot),
                  clientOpId: op,
                );
          return tag.toGraphQL();
        },
      );

  GraphQLObjectField<dynamic, dynamic> get personTagMembersApply =>
      GraphQLObjectField(
        'personTagMembersApply',
        graphQLBoolean.nonNullable(),
        arguments: [_ops, _clientOpId.field],
        resolve: (_, args) async {
          await _case.applyMembers(
            ownerId: getCredentials(args).sub,
            ops: [
              for (final op in args[_ops.name]! as List)
                Map<String, dynamic>.from(op as Map),
            ],
            clientOpId: _clientOpId.fromArgsNonNullable(args),
          );
          return true;
        },
      );

  GraphQLObjectField<dynamic, dynamic> get personTagSuggestionRecord =>
      GraphQLObjectField(
        'personTagSuggestionRecord',
        gqlTypePersonTagSuggestionState.nonNullable(),
        arguments: [_outcome.field, _clientOpId.field],
        resolve: (_, args) async => (await _case.recordSuggestion(
          ownerId: getCredentials(args).sub,
          outcome: _outcome.fromArgsNonNullable(args),
          clientOpId: _clientOpId.fromArgsNonNullable(args),
        )).toGraphQL(),
      );

  GraphQLObjectField<dynamic, dynamic> get personAutoTagPrefSet =>
      GraphQLObjectField(
        'personAutoTagPrefSet',
        gqlTypePersonAutoTag.nonNullable(),
        arguments: [_kind.fieldNonNullable, _showInFilters.field],
        resolve: (_, args) async => (await _case.setAutoTagPref(
          ownerId: getCredentials(args).sub,
          kind: _kind.fromArgsNonNullable(args),
          showInFilters: _showInFilters.fromArgsNonNullable(args),
        )).toJson(),
      );
}

/// `[PersonTagMemberOpInput!]` typed over `dynamic`, so a decoded
/// `List<dynamic>` of maps passes validation on executors that do not re-type
/// variable lists.
final class _PersonTagMemberOpListType
    extends GraphQLListType<dynamic, dynamic> {
  _PersonTagMemberOpListType() : super(gqlInputPersonTagMemberOp.nonNullable());

  @override
  GraphQLType<List<dynamic>, List<dynamic>> coerceToInputObject() => this;
}
