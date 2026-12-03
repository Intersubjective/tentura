import 'package:tentura_server/domain/use_case/phantom_case.dart';

import '../custom_types.dart';
import '../gql_nodel_base.dart';

final class QueryPhantomHiddenEntries extends GqlNodeBase {
  QueryPhantomHiddenEntries({PhantomCase? useCase})
    : _case = useCase ?? GetIt.I<PhantomCase>();

  final PhantomCase _case;

  static final _entryType = GraphQLObjectType('PhantomHiddenEntry', null)
    ..fields.addAll([
      field('id', graphQLString.nonNullable()),
      field('displayName', graphQLString.nonNullable()),
      field('ownerDisplayName', graphQLString.nonNullable()),
    ]);

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    GraphQLObjectField(
      'phantomHiddenEntries',
      GraphQLListType(_entryType.nonNullable()).nonNullable(),
      resolve: (_, args) async {
        final viewerId = getCredentials(args).sub;
        return [
          for (final entry in await _case.hiddenSharedEntries(viewerId: viewerId))
            {
              'id': entry.id,
              'displayName': entry.displayName,
              'ownerDisplayName': entry.ownerDisplayName,
            },
        ];
      },
    ),
  ];
}