import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/entity/phantom_tie.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';

import 'gql_nodel_base.dart';
import 'input/_input_types.dart';

final class PhantomTieFields extends GqlNodeBase {
  const PhantomTieFields();

  PhantomTieCase get _case => GetIt.I<PhantomTieCase>();

  static final _id = InputFieldString(fieldName: 'id');
  static final _fromId = InputFieldString(fieldName: 'fromId');
  static final _toId = InputFieldString(fieldName: 'toId');
  static final _kind = InputFieldString(fieldName: 'kind');
  static final _type = GraphQLObjectType('PhantomTie', null)
    ..fields.addAll([
      field('id', graphQLString.nonNullable()),
      field('fromId', graphQLString.nonNullable()),
      field('toId', graphQLString.nonNullable()),
      field('kind', graphQLString.nonNullable()),
    ]);

  GraphQLObjectField<dynamic, dynamic> get read => GraphQLObjectField(
    'phantomTies',
    GraphQLListType(_type.nonNullable()).nonNullable(),
    resolve: (_, args) async => [
      for (final tie in await _case.list(getCredentials(args).sub))
        {
          'id': tie.id,
          'fromId': tie.fromId,
          'toId': tie.toId,
          'kind': tie.kind.value,
        },
    ],
  );

  GraphQLObjectField<dynamic, dynamic> get create => GraphQLObjectField(
    'phantomTieCreate',
    graphQLString.nonNullable(),
    arguments: [_fromId.field, _toId.field, _kind.field],
    resolve: (_, args) {
      final author = getCredentials(args).sub;
      final kind = PhantomTieKind.fromValue(_kind.fromArgsNonNullable(args));
      if (kind == null) {
        throw const IdWrongException(description: 'Unknown suggested tie kind');
      }
      return _case.create(
        author: author,
        from: _subject(_fromId.fromArgsNonNullable(args)),
        to: _subject(_toId.fromArgsNonNullable(args)),
        kind: kind,
      );
    },
  );

  GraphQLObjectField<dynamic, dynamic> get delete => GraphQLObjectField(
    'phantomTieDelete',
    graphQLBoolean.nonNullable(),
    arguments: [_id.field],
    resolve: (_, args) => _case.delete(
      getCredentials(args).sub,
      _validateId(_id.fromArgsNonNullable(args)),
    ),
  );

  static PersonSubject _subject(String id) {
    final validated = _validateId(id);
    return validated.startsWith('PH')
        ? PersonSubject.phantom(validated)
        : PersonSubject.user(validated);
  }

  static String _validateId(String id) {
    if (id.isEmpty || id.contains('\u0000')) {
      throw const IdWrongException(description: 'Invalid suggested tie ID');
    }
    return id;
  }
}
