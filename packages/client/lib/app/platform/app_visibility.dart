import 'package:get_it/get_it.dart';

import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';

/// The app left the screen: outage banners wait for its return.
void onAppHidden() => _ifRegistered<RealtimeStatusCubit>(
  (status) => status.onAppHidden(),
);

/// The app is back on screen. The system may have suspended it meanwhile, so
/// the banner delays start afresh and the connection is checked right away.
void onAppReturned() {
  _ifRegistered<RealtimeStatusCubit>((status) => status.onAppReturned());
  _ifRegistered<NetworkReachability>((network) => network.probeNow());
  _ifRegistered<RemoteApiService>((remote) => remote.checkRealtimeNow());
}

/// The lifecycle handler can be mounted without the whole service graph.
void _ifRegistered<T extends Object>(void Function(T service) action) {
  if (GetIt.I.isRegistered<T>()) action(GetIt.I<T>());
}
