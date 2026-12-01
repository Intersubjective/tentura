import 'package:tentura_root/consts.dart' show kIdLength;
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/complaint_case.dart';

import '../gql_nodel_base.dart';
import '../input/_input_types.dart';

final class MutationComplaint extends GqlNodeBase {
  MutationComplaint([ComplaintCase? complaintCase])
    : _complaintCase = complaintCase ?? GetIt.I<ComplaintCase>();

  final ComplaintCase _complaintCase;

  List<GraphQLObjectField<dynamic, dynamic>> get all => [
    create,
  ];

  GraphQLObjectField<dynamic, dynamic> get create => GraphQLObjectField(
    'complaintCreate',
    graphQLBoolean.nonNullable(),
    arguments: [
      _idInput.field,
      _typeInput.field,
      _emailInput.field,
      _detailsInput.field,
    ],
    resolve: (_, args) => _complaintCase.create(
      userId: getCredentials(args).sub,
      id: _readTargetId(args),
      type: _typeInput.fromArgsNonNullable(args),
      email: _emailInput.fromArgsNonNullable(args),
      details: _detailsInput.fromArgsNonNullable(args),
    ),
  );

  static final _idInput = InputFieldString(fieldName: 'id');
  static final _phantomId = RegExp(r'^PH[0-9a-fA-F]{12}$');

  static String _readTargetId(Map<String, dynamic> args) {
    final id = _idInput.fromArgsNonNullable(args);
    if (id.length == kIdLength ||
        (id.length == kIdLength + 1 && _phantomId.hasMatch(id))) {
      return id;
    }
    throw const IdWrongException(description: 'Invalid complaint target');
  }

  static final _typeInput = InputFieldString(fieldName: 'type');

  static final _emailInput = InputFieldString(fieldName: 'email');

  static final _detailsInput = InputFieldString(fieldName: 'details');
}
