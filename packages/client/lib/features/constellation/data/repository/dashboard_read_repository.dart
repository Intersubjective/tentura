import 'package:injectable/injectable.dart';
import 'package:tentura/data/service/remote_api_service.dart';

import '../../domain/entity/field_dashboard.dart';
import '../../domain/port/dashboard_read_port.dart';
import '../gql/_g/dashboard.req.gql.dart';
import '../model/field_event_mapper.dart';

@LazySingleton(as: DashboardReadPort)
final class DashboardReadRepository implements DashboardReadPort {
  DashboardReadRepository(this._remote);
  final RemoteApiService _remote;

  Future<T> _send<T, V>(String? viewer, OperationRequest<T, V> request) async {
    final generation = _remote.authGeneration;
    if (viewer != null && viewer != _remote.realtimeAccountId) {
      throw StateError('Dashboard viewer changed');
    }
    final response = await _remote
        .request(request)
        .firstWhere((response) => response.dataSource == DataSource.Link);
    if (generation != _remote.authGeneration ||
        viewer != null && viewer != _remote.realtimeAccountId) {
      throw StateError('Dashboard session changed');
    }
    return response.dataOrThrow();
  }

  @override
  Future<DashboardSnapshot> fetch({
    required List<DashboardEntry> displayed,
    String? viewerId,
    String? continuation,
  }) async {
    final result = await _send(
      viewerId,
      GDashboardEventsReq(
        (b) => b
          ..fetchPolicy = FetchPolicy.NoCache
          ..vars.displayedRequestIds.replace(
            displayed.take(150).map((e) => e.id),
          )
          ..vars.continuation = continuation,
      ),
    );
    final page = result.dashboardEvents;
    return DashboardSnapshot(
      events: page.events.map(mapFieldEvent).toList(growable: false),
      totalUnread: page.totalUnread,
      openNew: page.openNew,
      unreadRequestIds: page.unreadRequestIds.toSet(),
      selection: page.selection,
      continuation: page.continuation,
    );
  }

  @override
  Future<DashboardReceipt> apply(
    String viewerId,
    DashboardCommand command,
    String operationId,
  ) async {
    final result = switch (command) {
      ReadEvent(:final eventKey) => (await _send(
        viewerId,
        GDashboardEventReadReq(
          (b) => b
            ..fetchPolicy = FetchPolicy.NoCache
            ..vars.eventKey = eventKey
            ..vars.operationId = operationId,
        ),
      )).dashboardEventRead,
      OpenDashboardRequest(:final beaconId, :final selection) => (await _send(
        viewerId,
        GDashboardRequestOpenReq(
          (b) => b
            ..fetchPolicy = FetchPolicy.NoCache
            ..vars.beaconId = beaconId
            ..vars.selection = selection
            ..vars.operationId = operationId,
        ),
      )).dashboardRequestOpen,
      ReadSelection(:final selection) => (await _send(
        viewerId,
        GDashboardEventsReadAllReq(
          (b) => b
            ..fetchPolicy = FetchPolicy.NoCache
            ..vars.selection = selection
            ..vars.operationId = operationId,
        ),
      )).dashboardEventsReadAll,
      UndoDashboardRead(:final receipt) => (await _send(
        viewerId,
        GDashboardReadUndoReq(
          (b) => b
            ..fetchPolicy = FetchPolicy.NoCache
            ..vars.receipt = receipt
            ..vars.operationId = operationId,
        ),
      )).dashboardReadUndo,
    };
    return (receipt: result.receipt, revision: result.revision);
  }
}
