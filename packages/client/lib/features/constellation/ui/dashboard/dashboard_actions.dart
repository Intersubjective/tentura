import 'dart:async';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import '../bloc/field_dashboard_cubit.dart';

enum DashboardPage { news, network, month }

/// Shared navigation only. Browsing a section does not mark its requests.
final class DashboardActions {
  const DashboardActions(this.cubit);
  final FieldDashboardCubit cubit;
  void show(DashboardPage page) => unawaited(
    GetIt.I<AppNavigator>().openPath(
      '$kPathConstellation/overview/${page.name}',
    ),
  );
  void open(DashboardEntry entry) {
    if (cubit.isClosed || !cubit.state.all.any((e) => e.id == entry.id)) return;
    _open(entry.id, entry.id);
  }

  void openEvent(DashboardEvent event) {
    if (cubit.isClosed || !cubit.state.news.any((e) => e.id == event.id)) {
      return;
    }
    _open(event.beaconId, event.id);
  }

  void _open(String beaconId, String eventId) {
    unawaited(cubit.markRead(eventId, undoable: false));
    unawaited(GetIt.I<AppNavigator>().openBeacon(beaconId));
  }
}
