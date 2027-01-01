import '../entity/field_dashboard.dart';

typedef DashboardReceipt = ({String receipt, int revision});

sealed class DashboardCommand {
  const DashboardCommand();
}

final class ReadEvent extends DashboardCommand {
  const ReadEvent(this.eventKey);
  final String eventKey;
}

final class OpenDashboardRequest extends DashboardCommand {
  const OpenDashboardRequest(this.beaconId, this.selection);
  final String beaconId;
  final String selection;
}

final class ReadSelection extends DashboardCommand {
  const ReadSelection(this.selection);
  final String selection;
}

final class UndoDashboardRead extends DashboardCommand {
  const UndoDashboardRead(this.receipt);
  final String receipt;
}

abstract interface class DashboardReadPort {
  Future<DashboardSnapshot> fetch({
    required List<DashboardEntry> displayed,
    String? viewerId,
    String? continuation,
  });

  Future<DashboardReceipt> apply(
    String viewerId,
    DashboardCommand command,
    String operationId,
  );
}
