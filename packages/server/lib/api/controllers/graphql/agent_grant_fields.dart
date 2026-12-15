import 'package:uuid/uuid.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_auth_repository_port.dart';
import 'package:tentura_server/domain/use_case/agent_grants_case.dart';

import 'gql_nodel_base.dart';
import 'input/_input_types.dart';

final gqlInputAgentGrantPolicy = GraphQLInputObjectType(
  'AgentGrantPolicyInput',
  inputFields: [
    GraphQLInputObjectField('confirmMode', graphQLString.nonNullable()),
    GraphQLInputObjectField('admissionMode', graphQLString.nonNullable()),
    GraphQLInputObjectField('dailyOutwardBudget', _NullableBudget()),
  ],
);

final _policyType = GraphQLObjectType('AgentGrantPolicy', null)
  ..fields.addAll([
    field('confirmMode', graphQLString.nonNullable()),
    field('admissionMode', graphQLString.nonNullable()),
    field('dailyOutwardBudget', graphQLInt),
  ]);

final _grantType = GraphQLObjectType('AgentGrant', null)
  ..fields.addAll([
    field('id', graphQLString.nonNullable()),
    field('clientName', graphQLString),
    field('verified', graphQLBoolean.nonNullable()),
    field('scopes', GraphQLListType(graphQLString.nonNullable())),
    field('version', graphQLString.nonNullable()),
    field('policy', _policyType.nonNullable()),
    field('createdAt', graphQLString.nonNullable()),
    field('lastUsedAt', graphQLString),
    field('revoked', graphQLBoolean.nonNullable()),
    field('revokedAt', graphQLString),
    field('preapprovalCount', graphQLInt.nonNullable()),
  ]);

final class AgentGrantFields extends GqlNodeBase {
  const AgentGrantFields();

  static final _id = InputFieldString(fieldName: 'id');
  static final _version = InputFieldString(fieldName: 'version');
  static final _scopes = InputFieldStringList(fieldName: 'scopes');
  static final _policy = GraphQLFieldInput(
    'policy',
    gqlInputAgentGrantPolicy.nonNullable(),
  );

  AgentGrantsCase get _case =>
      AgentGrantsCase(GetIt.I<AgentAuthRepositoryPort>());

  GraphQLObjectField<dynamic, dynamic> get list => GraphQLObjectField(
    'myAgentGrants',
    GraphQLListType(_grantType.nonNullable()),
    resolve: (_, args) async => [
      for (final assistant in await _case.list(getCredentials(args).sub))
        _present(assistant),
    ],
  );

  GraphQLObjectField<dynamic, dynamic> get update => GraphQLObjectField(
    'agentGrantUpdate',
    graphQLBoolean.nonNullable(),
    arguments: [_id.field, _scopes.field, _policy, _version.field],
    resolve: (_, args) {
      final userId = getCredentials(args).sub;
      final id = _grantId(args);
      final scopes = _scopes.fromArgs(args);
      final policy = _parsePolicy(args['policy']);
      if (scopes == null || policy == null) {
        throw GraphQLException.fromMessage('Invalid grant scopes or policy.');
      }
      return _case.update(
        userId,
        id,
        scopes.toSet().toList(),
        policy,
        _version.fromArgsNonNullable(args),
      );
    },
  );

  GraphQLObjectField<dynamic, dynamic> get revoke => GraphQLObjectField(
    'agentGrantRevoke',
    graphQLBoolean.nonNullable(),
    arguments: [_id.field],
    resolve: (_, args) =>
        _case.revoke(getCredentials(args).sub, _grantId(args)),
  );

  static String _grantId(Map<String, dynamic> args) {
    final id = _id.fromArgsNonNullable(args);
    if (!Uuid.isValidUUID(fromString: id)) throw IdWrongException(id: id);
    return id;
  }
}

AgentGrantPolicy? _parsePolicy(Object? input) => switch (input) {
  {
    'confirmMode': final String confirm,
    'admissionMode': final String admission,
    'dailyOutwardBudget': final int? budget,
  } =>
    parseAgentGrantPolicy(
      confirmMode: confirm,
      admissionMode: admission,
      dailyOutwardBudget: budget,
    ),
  _ => null,
};

Map<String, Object?> _present(ConnectedAssistant assistant) {
  final grant = assistant.grant;
  final policy = grant.consent.policy;
  return {
    'id': grant.consent.id,
    'clientName': assistant.clientName,
    'verified': assistant.verified,
    'preapprovalCount': assistant.preapprovalCount,
    'scopes': grant.consent.scopes,
    'version': grant.version,
    'policy': {
      'confirmMode': policy.confirmMode.value,
      'admissionMode': policy.admissionMode.value,
      'dailyOutwardBudget': policy.dailyOutwardBudget,
    },
    'createdAt': grant.createdAt.toUtc().toIso8601String(),
    'lastUsedAt': grant.lastUsedAt?.toUtc().toIso8601String(),
    'revoked': grant.revokedAt != null,
    'revokedAt': grant.revokedAt?.toUtc().toIso8601String(),
  };
}

// Keep the Int wire type while allowing null through input deserialization.
final class _NullableBudget extends GraphQLScalarType<int?, int?> {
  _NullableBudget();

  @override
  String get name => 'Int';

  @override
  String? get description => graphQLInt.description;

  @override
  GraphQLType<int?, int?> coerceToInputObject() => this;

  @override
  int? serialize(int? value) => value;

  @override
  int? deserialize(int? serialized) => serialized;

  @override
  ValidationResult<int?> validate(String key, Object? input) =>
      graphQLInt.validate(key, input);
}
