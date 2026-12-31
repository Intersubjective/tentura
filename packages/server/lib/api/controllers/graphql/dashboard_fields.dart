import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/constellation_field_events_port.dart';
import 'package:tentura_server/domain/use_case/dashboard_event_snapshot_case.dart';
import 'package:tentura_server/domain/use_case/dashboard_read_commands_case.dart';

import 'custom_types.dart';
import 'gql_nodel_base.dart';
import 'input/_input_types.dart';
import 'mappers/constellation_gql_maps.dart';

final class DashboardFields extends GqlNodeBase {
  const DashboardFields();

  static final _displayed = InputFieldStringList(
    fieldName: 'displayedRequestIds',
  );
  static final _continuation = InputFieldString(fieldName: 'continuation');
  static final _eventKey = InputFieldString(fieldName: 'eventKey');
  static final _beaconId = InputFieldString(fieldName: 'beaconId');
  static final _selection = InputFieldString(fieldName: 'selection');
  static final _receipt = InputFieldString(fieldName: 'receipt');
  static final _operationId = InputFieldString(fieldName: 'operationId');

  static String _bounded(String value) {
    if (value.length > kDashboardReadStringLimit || value.trim().isEmpty) {
      throw const IdWrongException(description: 'Invalid Dashboard input');
    }
    return value;
  }

  GraphQLObjectField<dynamic, dynamic> get dashboardEvents =>
      GraphQLObjectField(
        'dashboardEvents',
        gqlTypeDashboardEventSnapshot.nonNullable(),
        arguments: [_displayed.fieldNullable, _continuation.fieldNullable],
        resolve: (_, args) async {
          final viewer = getCredentials(args).sub;
          final cursor = _continuation.fromArgs(args);
          final page = await GetIt.I<DashboardEventSnapshotCase>().readSnapshot(
            displayedRequestIds: _displayed.fromArgs(args) ?? const [],
            continuation: cursor == null ? null : _bounded(cursor),
            viewerId: viewer,
          );
          return dashboardEventSnapshotToGqlMap(page);
        },
      );

  List<GraphQLObjectField<dynamic, dynamic>> get commands => [
    _command(
      'dashboardEventRead',
      [_eventKey],
      (useCase, args, op, viewer) => useCase.readEvent(
        eventKey: _bounded(_eventKey.fromArgsNonNullable(args)),
        operationId: op,
        viewerId: viewer,
      ),
    ),
    _command(
      'dashboardRequestOpen',
      [_beaconId, _selection],
      (useCase, args, op, viewer) => useCase.openRequest(
        beaconId: _bounded(_beaconId.fromArgsNonNullable(args)),
        selection: _bounded(_selection.fromArgsNonNullable(args)),
        operationId: op,
        viewerId: viewer,
      ),
    ),
    _command(
      'dashboardEventsReadAll',
      [_selection],
      (useCase, args, op, viewer) => useCase.markAll(
        selection: _bounded(_selection.fromArgsNonNullable(args)),
        operationId: op,
        viewerId: viewer,
      ),
    ),
    _command(
      'dashboardReadUndo',
      [_receipt],
      (useCase, args, op, viewer) => useCase.undo(
        receipt: _bounded(_receipt.fromArgsNonNullable(args)),
        operationId: op,
        viewerId: viewer,
        requireUnexpiredReceipt: true,
      ),
    ),
  ];

  GraphQLObjectField<dynamic, dynamic> _command(
    String name,
    List<InputFieldString> inputs,
    Future<DashboardReadResult> Function(
      DashboardReadCommandsCase useCase,
      Map<String, dynamic> args,
      String operationId,
      String viewerId,
    )
    execute,
  ) => GraphQLObjectField(
    name,
    gqlTypeDashboardReadResult.nonNullable(),
    arguments: [for (final input in inputs) input.field, _operationId.field],
    resolve: (_, args) async {
      final viewer = getCredentials(args).sub;
      final result = await execute(
        GetIt.I<DashboardReadCommandsCase>(),
        args,
        _operationId.fromArgsNonNullable(args),
        viewer,
      );
      return {'receipt': result.receipt, 'revision': result.revision};
    },
  );
}
