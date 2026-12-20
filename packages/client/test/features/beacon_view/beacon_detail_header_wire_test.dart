import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_screen_harness.dart';
import 'request_overview_fixtures.dart' show overviewGallery, overviewSituation;
import 'request_phone_fixtures.dart';

const _requestId = 'Brequest00001';
const _author = Profile(id: 'Uviewer000001', displayName: 'Alex');
const _title = 'Help move the library shelves';
const _imageId = 'Ilibrary00001';
const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};

const _helper = Profile(id: 'Uhelper000001', displayName: 'Jo');
const _helperRows = [
  {
    '__typename': 'beacon_help_offer',
    'user': {
      '__typename': 'user',
      'id': 'Uhelper000001',
      'display_name': 'Jo',
      'description': '',
    },
  },
];

Map<String, dynamic> _response({
  required bool withHelper,
  String title = _title,
}) => {
  '__typename': 'query_root',
  'blocked_request_author': <Object>[],
  'beacon_by_pk': {
    '__typename': 'beacon',
    'id': _requestId,
    'title': title,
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
    'admitted_helpers': withHelper ? _helperRows : <Object>[],
    'help_offers_aggregate': _emptyOffers,
    'unanswered_help_offers': _emptyOffers,
    'admitted_helpers_aggregate': withHelper
        ? {
            '__typename': 'beacon_help_offer_aggregate',
            'aggregate': {
              '__typename': 'beacon_help_offer_aggregate_fields',
              'count': 1,
            },
          }
        : _emptyOffers,
  },
};

Future<BeaconViewCubit> _loadRequest(
  WidgetTester tester, {
  bool withHelper = false,
  String title = _title,
}) async {
  final sent = <WireSent>[];
  final realtime = buildTestRealtimeSync();
  addTearDown(realtime.port.dispose);
  late BeaconViewCubit cubit;
  await tester.runAsync(() async {
    await withRemoteWire(
      {
        'BeaconFetchById': _response(withHelper: withHelper, title: title),
        'BeaconAdmittedHelpersRoster': {
          '__typename': 'query_root',
          'beacon_by_pk': {
            '__typename': 'beacon',
            'id': _requestId,
            'admitted_helpers': withHelper ? _helperRows : <Object>[],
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
  return cubit;
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets('a Request loaded from GraphQL opens with a wide Discussion', (
    tester,
  ) async {
    resetBeaconSplitNowPaneWidth();
    addTearDown(resetBeaconSplitNowPaneWidth);
    final cubit = await _loadRequest(tester);
    await pumpBeaconViewHarness(
      tester,
      size: const Size(1440, 900),
      beaconState: cubit.state,
      beaconViewCubit: cubit,
      threadsState: beaconViewHarnessThreadsState(authorId: _author.id),
      host: beaconViewHarnessHost(beaconId: _requestId),
      viewTab: 'now',
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(inside(requestDetailHeader, find.text(_title)), findsOneWidget);
    expect(
      tester.getSize(find.byType(BeaconRoomSurface)).width,
      closeTo(540.4, 0.5),
    );
  });

  testWidgets(
    'A Request read from GraphQL puts its title, status and photo in the body',
    (tester) async {
      final cubit = await _loadRequest(tester);
      expect(cubit.state.beacon.displayImages.single.id, _imageId);
      await pumpBeaconViewHarness(
        tester,
        size: kBeaconViewHarnessCompact,
        beaconState: cubit.state,
        beaconViewCubit: cubit,
        threadsState: beaconViewHarnessThreadsState(authorId: _author.id),
      );

      expect(tester.takeException(), isNull);
      expect(
        inside(find.byType(TenturaTopBar), find.text(_title)),
        findsOneWidget,
        reason: 'The single-pane toolbar carries the Request title',
      );
      expect(requestDetailHeader, findsOneWidget);
      expect(inside(requestDetailHeader, find.text(_title)), findsOneWidget);
      final pill = inside(requestDetailHeader, find.byType(TenturaStatusPill));
      expect(inside(pill, find.text('Looking for helpers')), findsOneWidget);
      final gallery = overviewGallery;
      expect(
        inside(requestDetailHeader, find.byType(BeaconImageGallery)),
        findsNothing,
      );
      expect(
        tester.getRect(overviewSituation).bottom,
        lessThanOrEqualTo(tester.getTopLeft(gallery).dy),
      );
      expect(inside(gallery, find.byType(TenturaPhotoCollage)), findsOneWidget);
    },
  );

  testWidgets(
    'Desktop Discussion shows the admitted helper in its participant subtitle',
    (tester) async {
      final cubit = await _loadRequest(tester, withHelper: true);
      expect(cubit.state.beacon.admittedHelperCount, 1);
      expect(cubit.state.beacon.admittedHelperUsers.single.id, _helper.id);
      await pumpBeaconViewHarness(
        tester,
        size: const Size(1440, 900),
        beaconState: cubit.state,
        beaconViewCubit: cubit,
        threadsState: beaconViewHarnessThreadsState(authorId: _author.id),
        host: beaconViewHarnessHost(beaconId: _requestId),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final discussion = find.byType(BeaconRoomSurface);
      expect(discussion, findsOneWidget);
      expect(inside(discussion, find.text('Only you so far')), findsNothing);
      final pile = inside(
        discussion,
        find.byType(BeaconInvolvedPeopleFacePile),
      );
      expect(pile, findsOneWidget);
      expect(inside(discussion, find.text('Discussion')), findsOneWidget);
      final avatars = tester.widget<TenturaAvatarStack>(
        inside(pile, find.byType(TenturaAvatarStack)),
      );
      expect(
        avatars.profiles.map((profile) => profile.id),
        containsAll([_author.id, _helper.id]),
      );
    },
  );

  for (final (name, phone) in [
    ('the 362x659 reference phone', kRequestRuPhone),
    ('the 375x667 QA phone', kPhoneSurface),
  ]) {
    testWidgets(
      'A Request read from GraphQL opens on Discussion on $name with its '
      'title in the toolbar and the tabs pinned under it',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final cubit = await _loadRequest(tester, title: kRequestLongRuTitle);
        expect(cubit.state.beacon.title, kRequestLongRuTitle);
        expect(cubit.state.beacon.displayImages.single.id, _imageId);
        await pumpBeaconViewHarness(
          tester,
          size: phone,
          locale: const Locale('ru'),
          beaconState: cubit.state,
          beaconViewCubit: cubit,
          threadsState: beaconViewHarnessThreadsState(authorId: _author.id),
          host: beaconViewHarnessHost(beaconId: _requestId),
          viewTab: 'threads',
        );
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(tester.takeException(), isNull);
        final bar = find.descendant(
          of: find.byType(BeaconViewScreen),
          matching: find.byType(TenturaTopBar),
        );
        expect(bar, findsOneWidget);
        expect(
          tester.getSize(inside(bar, find.byType(NavigationToolbar))).height,
          closeTo(56, 0.5),
          reason: 'The toolbar row is the compact 56px bar',
        );
        expect(
          tester.getSize(bar).height,
          lessThanOrEqualTo(56 + LinearPiActive.height + 0.5),
          reason: 'Only the existing loading strip slot sits under the row',
        );
        final back = inside(bar, find.byIcon(Icons.arrow_back));
        expect(back, findsOneWidget, reason: 'The toolbar keeps Back');
        final barTitle = inside(bar, find.text(kRequestLongRuTitle));
        expect(barTitle, findsOneWidget);
        expect(
          tester.getRect(back).right,
          lessThanOrEqualTo(tester.getRect(barTitle).left),
          reason: 'Back comes before the title',
        );
        final title = tester.widget<Text>(barTitle);
        expect(title.maxLines, 1);
        expect(title.overflow, TextOverflow.ellipsis);
        expect(
          tester.getSemantics(barTitle).label,
          contains(kRequestLongRuTitle),
          reason: 'The cut title is still read out in full',
        );
        final tabs = find.byType(BeaconSurfaceTabs);
        expect(tabs, findsOneWidget);
        expect(
          tester.getTopLeft(tabs).dy,
          closeTo(tester.getBottomLeft(bar).dy, 0.5),
          reason: 'The tabs touch the toolbar from the first reveal',
        );
        expect(tester.getSize(tabs).height, closeTo(48, 0.5));
        expect(requestDetailHeader, findsNothing);
        expect(find.byType(BeaconImageGallery), findsNothing);
        semantics.dispose();
      },
    );
  }
}
