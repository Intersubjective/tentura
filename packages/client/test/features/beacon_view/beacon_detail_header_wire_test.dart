import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_screen_harness.dart';

const _requestId = 'Brequest00001';
const _author = Profile(id: 'Uviewer000001', displayName: 'Alex');
const _title = 'Help move the library shelves';
const _imageId = 'Ilibrary00001';
const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};

final _response = {
  '__typename': 'query_root',
  'blocked_request_author': <Object>[],
  'beacon_by_pk': {
    '__typename': 'beacon',
    'id': _requestId,
    'title': _title,
    'description': '',
    'needs': '',
    'tags': '',
    'created_at': '2026-06-01T12:00:00Z',
    'updated_at': '2026-06-15T12:00:00Z',
    'status': 0,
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
    'author': {
      '__typename': 'user',
      'id': _author.id,
      'display_name': _author.displayName,
      'description': '',
    },
    'beacon_images': [
      {
        '__typename': 'beacon_image',
        'image': {
          '__typename': 'image',
          'id': _imageId,
          'author_id': _author.id,
          'hash': '',
          'width': 800,
          'height': 600,
          'created_at': '2026-06-15T12:00:00Z',
        },
      },
    ],
    'post_draft_attachments': <Object>[],
    'active_help_offers': <Object>[],
    'participant_help_offers': <Object>[],
    'admitted_helpers': <Object>[],
    'help_offers_aggregate': _emptyOffers,
    'unanswered_help_offers': _emptyOffers,
    'admitted_helpers_aggregate': _emptyOffers,
  },
};

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'A Request read from GraphQL puts its title, status and photo in the body',
    (tester) async {
      final sent = <WireSent>[];
      final realtime = buildTestRealtimeSync();
      addTearDown(realtime.port.dispose);
      late BeaconViewCubit cubit;
      await tester.runAsync(() async {
        await withRemoteWire(
          {
            'BeaconFetchById': _response,
            'BeaconAdmittedHelpersRoster': {
              '__typename': 'query_root',
              'beacon_by_pk': {
                '__typename': 'beacon',
                'id': _requestId,
                'admitted_helpers': <Object>[],
              },
            },
          },
          sent,
          (remote) async {
            final repo = BeaconRepository(remote, realtime.port);
            cubit = BeaconViewCubit(
              id: _requestId,
              myProfile: _author,
              beaconViewCase: buildTestBeaconViewCase(
                beaconRepo: repo,
                realtimeSyncCase: realtime.case_,
              ),
              effects: FakeUiEffectPort(),
            );
            addTearDown(() => tester.runAsync(repo.dispose));
            addTearDown(() => tester.runAsync(cubit.close));
            if (!cubit.state.beaconContextLoaded) {
              await cubit.stream
                  .firstWhere((s) => s.beaconContextLoaded)
                  .timeout(const Duration(seconds: 5));
            }
            await pumpEventQueue();
          },
        );
      });
      expect(
        sent
            .where((request) => request.operationName == 'BeaconFetchById')
            .map((request) => request.variables['id']),
        contains(_requestId),
      );
      expect(cubit.state.beacon.displayImages.single.id, _imageId);
      await pumpBeaconViewHarness(
        tester,
        size: kBeaconViewHarnessCompact,
        beaconState: cubit.state,
        beaconViewCubit: cubit,
        threadsState: beaconViewHarnessThreadsState(authorId: _author.id),
      );

      expect(tester.takeException(), isNull);
      expectNoAppBarTitleText(tester);
      expect(requestDetailHeader, findsOneWidget);
      expect(inside(requestDetailHeader, find.text(_title)), findsOneWidget);
      final pill = inside(requestDetailHeader, find.byType(TenturaStatusPill));
      expect(inside(pill, find.text('Looking for helpers')), findsOneWidget);
      final gallery = inside(
        requestDetailHeader,
        find.byType(BeaconImageGallery),
      );
      expect(inside(gallery, find.byType(TenturaPhotoCollage)), findsOneWidget);
    },
  );
}
