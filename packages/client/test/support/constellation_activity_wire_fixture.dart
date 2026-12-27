import 'package:http/testing.dart';

import '../data/service/remote_api_client/retry_later_wire_support.dart';

const constellationActivityOperation = 'ConstellationActivityFetch';

/// The `constellationActivity` object as the V2 server answers it.
Map<String, Object?> constellationActivityJson({
  required String asOf,
  List<Map<String, Object?>> events = const [],
}) => {
  '__typename': 'v2_ConstellationActivity',
  'asOf': asOf,
  'events': events,
};

Map<String, Object?> constellationActivityEventJson(
  String personId,
  String beaconId,
  String slot,
) => {
  '__typename': 'v2_ConstellationActivityEvent',
  'personId': personId,
  'beaconId': beaconId,
  'slot': slot,
};

/// Stub server that answers `ConstellationActivityFetch` with the JSON given by
/// [activity] (`attempt` is 1-based per variables) and records every call with
/// its variables. Use `client` with `withRemote`.
({MockClient client, List<RecordedCall> calls}) constellationActivityServer(
  Map<String, Object?> Function(RecordedCall call, int attempt) activity,
) => stubServer((call, attempt) {
  if (call.operation != constellationActivityOperation) {
    throw StateError('Unexpected operation ${call.operation}');
  }
  return jsonResponse({
    'data': {
      '__typename': 'query_root',
      'constellationActivity': activity(call, attempt),
    },
  });
});
