import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';

import 'gql_nodel_base.dart';
import 'input/_input_types.dart';

final class PhantomCapabilityLabelFields extends GqlNodeBase {
  const PhantomCapabilityLabelFields();

  PhantomCase get _case => GetIt.I<PhantomCase>();

  static final _phantomId = InputFieldString(fieldName: 'phantomId');
  static final _slugs = InputFieldStringList(fieldName: 'slugs');

  GraphQLObjectField<dynamic, dynamic> get read => GraphQLObjectField(
    'phantomCapabilityLabels',
    GraphQLListType(graphQLString.nonNullable()),
    arguments: [_phantomId.field],
    resolve: (_, args) => _case.capabilityLabels(
      ownerId: getCredentials(args).sub,
      id: _phantomId.fromArgsNonNullable(args),
    ),
  );

  GraphQLObjectField<dynamic, dynamic> get replace => GraphQLObjectField(
    'phantomCapabilityLabelsSet',
    graphQLBoolean.nonNullable(),
    arguments: [_phantomId.field, _slugs.field],
    resolve: (_, args) => _case.setCapabilityLabels(
      ownerId: getCredentials(args).sub,
      id: _phantomId.fromArgsNonNullable(args),
      slugs:
          _slugs.fromArgs(args) ??
          (throw const IdWrongException(
            description: 'Missing capability slugs',
          )),
    ),
  );
}
