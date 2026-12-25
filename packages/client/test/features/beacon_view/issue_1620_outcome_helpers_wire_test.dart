import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

const _requestId = 'Boutcome00001';

Map<String, Object?> _user(String id, String name) => {
  '__typename': 'user',
  'id': id,
  'display_name': name,
  'description': '',
};

Map<String, Object?> _helper(String id, String name) => {
  '__typename': 'beacon_admitted_helper',
  'user': _user(id, name),
};

Map<String, Object?> _aggregate(int count) => {
  '__typename': 'beacon_admitted_helper_aggregate',
  'aggregate': {
    '__typename': 'beacon_admitted_helper_aggregate_fields',
    'count': count,
  },
};

Map<String, dynamic> _fetchByIdResponse() => {
  '__typename': 'query_root',
  'blocked_request_author': <Object>[],
  'beacon_by_pk': {
    '__typename': 'beacon',
    'id': _requestId,
    'title': 'Move shelves',
    'description': '',
    'needs': '',
    'tags': '',
    'created_at': '2026-06-01T12:00:00Z',
    'updated_at': '2026-06-15T12:00:00Z',
    'status': BeaconStatus.closed.smallintValue,
    'kind': 0,
    'forward_policy': 1,
    'cover_source': 0,
    'viewer_can_forward': true,
    'is_discoverable': true,
    'can_read_content': true,
    'can_read_involvement': true,
    'can_read_admitted_helpers': true,
    'access_level': BeaconAccessLevel.author.value,
    'access_reasons': BeaconAccessReason.author.bit,
    'post_lifetime_hours': null,
    'last_activity_at': '2026-06-15T12:00:00Z',
    'post_root_message_id': null,
    'author': _user('Uauthor00001', 'Author'),
    'beacon_images': <Object>[],
    'post_draft_attachments': <Object>[],
    'active_help_offers': <Object>[],
    'participant_help_offers': <Object>[],
    'help_offers_aggregate': {
      '__typename': 'beacon_help_offer_aggregate',
      'aggregate': null,
    },
    'unanswered_help_offers': {
      '__typename': 'beacon_help_offer_aggregate',
      'aggregate': null,
    },
    'admitted_helpers': [
      _helper('Uhelper00001', 'Alex'),
      _helper('Uhelper00002', 'Sam'),
      _helper('Uhelper00003', 'Jo'),
    ],
    'admitted_helpers_aggregate': _aggregate(4),
  },
};

void main() {
  test('BeaconFetchById keeps total helper count when preview rows are capped', () async {
    final sent = <WireSent>[];
    final realtime = buildTestRealtimeSync();
    try {
      await withRemoteWire(
      {'BeaconFetchById': _fetchByIdResponse()},
      sent,
      (remote) async {
        final repo = BeaconRepository(remote, realtime.port);
        final beacon = await repo.fetchBeaconById(_requestId);
        expect(beacon.admittedHelperUsers.map((p) => p.displayName), [
          'Alex',
          'Sam',
          'Jo',
        ]);
        expect(beacon.admittedHelperCount, 4);
        expect(
          sent.map((s) => s.operationName),
          contains('BeaconFetchById'),
        );
      },
    );
    } finally {
      await realtime.port.dispose();
    }
  });
}