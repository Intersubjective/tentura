import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import '../bloc/field_dashboard_cubit.dart';

enum DashboardPage { news, network, month }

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

  void openEvent(DashboardEvent event) {
    if (cubit.isClosed || !cubit.state.news.any((e) => e.id == event.id)) {
      return;
    }
    _open(event.beaconId);
  }

  void _open(String beaconId) {
    // A second tap can reach the same row before navigation paints.
    if (_opening) return;
    _opening = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _opening = false);
    unawaited(cubit.openRequest(beaconId));
    unawaited(GetIt.I<AppNavigator>().openBeacon(beaconId));
  }
}
