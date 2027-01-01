import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import '../bloc/field_dashboard_cubit.dart';

enum DashboardPage { news, network, month, results, friends, friendRequests }

/// Shared navigation only. Browsing a section does not mark its requests.
final class DashboardActions {
  DashboardActions(this.cubit);
  final FieldDashboardCubit cubit;
  bool _opening = false;

  void show(DashboardPage page) => unawaited(
    GetIt.I<AppNavigator>().openPath(
      '$kPathConstellation/overview/${page.name}',
    ),
  );
  void open(DashboardEntry entry) {
    if (cubit.isClosed || !cubit.state.all.any((e) => e.id == entry.id)) return;
    _open(entry.id);
  }

  void openFriendRequest(String id) {
    if (cubit.isClosed) return;
    final state = cubit.state;
    if (!state.friends.items.any((p) => p.representative.beaconId == id) &&
        !state.friendRequests.items.any((r) => r.beaconId == id)) {
      return;
    }
    final entry = state.all.where((e) => e.id == id).firstOrNull;
    if (entry == null) {
      unawaited(GetIt.I<AppNavigator>().openBeacon(id));
    } else {
      open(entry);
    }
  }

  void openResult(String id) {
    if (cubit.isClosed) return;
    final result = cubit.state.results.items
        .where((r) => r.beaconId == id)
        .firstOrNull;
    if (result == null) return;
    final closure = cubit.state.news
        .where(
          (e) =>
              e.type == DashboardEventType.closure &&
              e.beaconId == id &&
              e.occurredAt.isAtSameMomentAs(result.closedAt),
        )
        .firstOrNull;
    if (closure != null) {
      // Results refer to one closure, not every event for this Request.
      _open(id, closureId: closure.id);
    } else {
      unawaited(GetIt.I<AppNavigator>().openBeacon(id));
    }
  }

  void openEvent(DashboardEvent event) {
    if (cubit.isClosed || !cubit.state.news.any((e) => e.id == event.id)) {
      return;
    }
    _open(event.beaconId);
  }

  void _open(String beaconId, {String? closureId}) {
    // A second tap can reach the same row before navigation paints.
    if (_opening) return;
    _opening = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _opening = false);
    unawaited(
      closureId == null
          ? cubit.openRequest(beaconId)
          : cubit.markRead(closureId, undoable: false),
    );
    unawaited(GetIt.I<AppNavigator>().openBeacon(beaconId));
  }
}
