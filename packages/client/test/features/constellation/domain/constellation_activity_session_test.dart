import 'package:tentura/features/constellation/domain/activity/constellation_activity_session.dart';

import 'constellation_activity_session_contract.dart'
    show ActivityConnection, ActivityField, checkLiveActivity;

void main() => checkLiveActivity(_connect);

/// One binding for every scenario, including the repository-backed read.
ActivityConnection _connect(ActivityField field) {
  final session = ConstellationActivitySession(
    activity: field.activity,
    clock: field.clock,
    wakeUp: field.wakeUp,
    output: field.timeline,
    viewerId: field.viewer,
    accountReady: field.accountReady,
    visible: field.visible,
    tickersEnabled: field.tickersEnabled,
    mapMode: field.mapMode,
    settingOn: field.settingOn,
    reduceMotion: field.reduceMotion,
    beaconIds: field.ids,
    onScreenIds: field.onScreen,
    allowedPairs: field.allowed,
  );
  return (
    update: () => session.update(
      viewerId: field.viewer,
      accountReady: field.accountReady,
      visible: field.visible,
      tickersEnabled: field.tickersEnabled,
      mapMode: field.mapMode,
      settingOn: field.settingOn,
      reduceMotion: field.reduceMotion,
      beaconIds: field.ids,
      onScreenIds: field.onScreen,
      allowedPairs: field.allowed,
    ),
    dispose: session.dispose,
  );
}
