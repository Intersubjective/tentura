import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/dashboard_read_commands_case.dart';

/// Test observations. A missing list differs from an explicit empty delta.
typedef CommandResult = ({
  Comparable<Object> revision,
  String? receipt,
  List<String>? keys,
});

/// Keep the concrete API mapping separate from RequestContext and assertions.
final class DashboardCommandBindings {
  DashboardCommandBindings() {
    expect(getIt.isRegistered<DashboardReadCommandsCase>(), isTrue);
  }

  late final _case = getIt<DashboardReadCommandsCase>();

  Future<CommandResult> read(String key, String op) =>
      _observe(_case.readEvent(eventKey: key, operationId: op));

  Future<CommandResult> open(String id, String selection, String op) =>
      _observe(
        _case.openRequest(beaconId: id, selection: selection, operationId: op),
      );

  Future<CommandResult> all(String selection, String op) =>
      _observe(_case.markAll(selection: selection, operationId: op));

  Future<CommandResult> undo(String receipt, String op) =>
      _observe(_case.undo(receipt: receipt, operationId: op));

  // Match the exact receipt-only record. Adding inline keys to the response
  // requires projecting them here rather than silently dropping a field.
  Future<CommandResult> _observe(
    Future<({String receipt, int revision})> pending,
  ) async {
    final result = await pending;
    return (revision: result.revision, receipt: result.receipt, keys: null);
  }
}
