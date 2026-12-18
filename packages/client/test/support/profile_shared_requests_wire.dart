import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/profile_view/data/repository/profile_shared_beacons_repository.dart'
    show ProfileSharedBeaconsRepository;
import 'package:tentura/features/profile_view/domain/use_case/profile_shared_beacons_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'remote_wire_harness.dart';
import 'test_realtime_sync.dart';

const sharedForwardedTitle = 'Принести лестницу';
const sharedTogetherTitle = 'Принести инструменты';
String sharedTitleAt(String title, int i) => i == 0 ? title : '$title ${i + 1}';
const sharedTargetId = 'Uhelper000001';
const _createdAt = '2026-06-30T12:00:00Z';
const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};

Map<String, Object?> sharedRequestWireRow(String id, String title) => {
  '__typename': 'beacon',
  'id': id,
  'title': title,
  'description': '',
  'needs': '',
  'tags': '',
  'created_at': _createdAt,
  'updated_at': _createdAt,
  'status': BeaconStatus.open.smallintValue,
  'kind': 0,
  'forward_policy': 1,
  'cover_source': 0,
  'is_discoverable': true,
  'can_read_content': true,
  'author': {
    '__typename': 'user',
    'id': 'Uviewer000001',
    'display_name': 'Анна',
    'description': '',
  },
  'beacon_images': <Object>[],
  'help_offers_aggregate': {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': {
      '__typename': 'beacon_help_offer_aggregate_fields',
      'count': 1,
    },
  },
  'active_help_offers': [
    {'__typename': 'beacon_help_offer', 'user_id': sharedTargetId},
  ],
  'participant_help_offers': <Object>[],
  'unanswered_help_offers': _emptyOffers,
  'admitted_helpers_aggregate': _emptyOffers,
};

Map<String, Map<String, dynamic>> _sharedRequestResponses({
  int forwardedCount = 1,
  int togetherCount = 0,
  String note = '',
}) => {
  'ProfileForwardedToUser': {
    '__typename': 'query_root',
    'beacon_forward_edge': [
      for (var i = 0; i < forwardedCount; i++)
        {
          '__typename': 'beacon_forward_edge',
          'id': 'Fforward0000$i',
          'note': note,
          'recipient_rejected': false,
          'recipient_rejection_message': '',
          'created_at': _createdAt,
          'beacon': {
            ...sharedRequestWireRow(
              'Bforward0000$i',
              sharedTitleAt(sharedForwardedTitle, i),
            ),
            'help_offers': [
              {'__typename': 'beacon_help_offer', 'user_id': sharedTargetId},
            ],
            'forward_edges': <Object>[],
          },
        },
    ],
  },
  'ProfileCoCommitted': {
    '__typename': 'query_root',
    'beacon': [
      for (var i = 0; i < togetherCount; i++)
        {
          ...sharedRequestWireRow(
            'Btogether00$i',
            sharedTitleAt(sharedTogetherTitle, i),
          ),
          'help_offers': [
            {
              '__typename': 'beacon_help_offer',
              'user_id': sharedTargetId,
              'message': '',
              'help_type': null,
            },
          ],
        },
    ],
  },
};

Future<ProfileSharedBeaconsCubit> loadSharedRequests(
  WidgetTester tester, {
  int forwardedCount = 1,
  int togetherCount = 0,
  String note = '',
}) async {
  final realtime = buildTestRealtimeSync();
  addTearDown(realtime.port.dispose);
  final sent = <WireSent>[];
  const timeout = Duration(seconds: 10);
  final cubit = (await tester.runAsync(() async {
    late ProfileSharedBeaconsCubit loaded;
    await withRemoteWire(
      _sharedRequestResponses(
        forwardedCount: forwardedCount,
        togetherCount: togetherCount,
        note: note,
      ),
      sent,
      (remote) async {
        loaded = ProfileSharedBeaconsCubit(
          meId: 'Uviewer000001',
          targetId: sharedTargetId,
          profileSharedBeaconsCase: ProfileSharedBeaconsCase(
            ProfileSharedBeaconsRepository(remote),
            realtime.case_,
          ),
        );
        addTearDown(loaded.close);
        if (loaded.state.isLoading) {
          await loaded.stream.firstWhere((s) => !s.isLoading).timeout(timeout);
        }
      },
    ).timeout(timeout);
    return loaded;
  }))!;
  expect(cubit.state.loadError, isNull);
  expect(
    sent.map((request) => request.operationName),
    unorderedEquals([
      'ProfileForwardedToUser',
      'ProfileCoCommitted',
    ]),
  );

  return cubit;
}
