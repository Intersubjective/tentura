import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/ui/widget/beacon_gallery_viewer.dart';
import 'package:tentura/ui/widget/beacon_image.dart';

import '../../design_system/support/photo_fixture.dart';
import '../../design_system/support/surface_widget_harness.dart';
import '../../features/beacon_view/beacon_view_case_test_support.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../effect/fake_ui_effect_port.dart';

const _requestId = 'Brequest00001';
const _photoId = 'Iphoto000001';
const _date = '2026-06-01T12:00:00Z';
const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};

const _response = {
  '__typename': 'query_root',
  'blocked_request_author': <Object>[],
  'beacon_by_pk': {
    '__typename': 'beacon',
    'id': _requestId,
    'title': 'Принести лестницу',
    'description': '',
    'needs': '',
    'tags': '',
    'created_at': _date,
    'updated_at': _date,
    'status': 0,
    'kind': 0,
    'forward_policy': 1,
    'cover_source': 0,
    'viewer_can_forward': true,
    'is_discoverable': true,
    'author': {
      '__typename': 'user',
      'id': 'Ualice',
      'display_name': 'Алиса',
      'description': '',
    },
    'beacon_images': [
      {
        '__typename': 'beacon_image',
        'image': {
          '__typename': 'image',
          'id': _photoId,
          'hash': '',
          'height': 300,
          'width': 400,
          'author_id': 'Ualice',
          'created_at': _date,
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

Future<Beacon> _loadRequest() async {
  final realtime = buildTestRealtimeSync();
  const limit = Duration(seconds: 10);
  late Beacon beacon;
  try {
    await withRemoteWire({'BeaconFetchById': _response}, [], (remote) async {
      final repository = BeaconRepository(remote, realtime.port);
      final cubit = BeaconViewCubit(
        id: _requestId,
        myProfile: const Profile(id: 'Uviewer000001'),
        beaconViewCase: buildTestBeaconViewCase(
          beaconRepo: repository,
          realtimeSyncCase: realtime.case_,
        ),
        effects: FakeUiEffectPort(),
      );
      try {
        final state = cubit.state.beaconContextLoaded
            ? cubit.state
            : await cubit.stream
                  .firstWhere((state) => state.beaconContextLoaded)
                  .timeout(limit);
        beacon = state.beacon;
      } finally {
        await cubit.close();
        await repository.dispose();
      }
    }).timeout(limit);
  } finally {
    await realtime.port.dispose();
  }
  return beacon;
}

void main() {
  testWidgets(
    'a Request photo has an inset hairline and opens the first image',
    (
      tester,
    ) async {
      final beacon = (await tester.runAsync(_loadRequest))!;
      expect(beacon.displayImages.single.id, _photoId);

      final provider = testPhotoProvider();
      final requestedUrls = <String>[];
      await pumpSurfaceWidget(
        tester,
        TenturaTheme.light(),
        SizedBox(
          width: 300,
          child: BeaconImage(
            beacon: beacon,
            imageProviderFor: (url) {
              requestedUrls.add(url);
              return provider;
            },
            enableGalleryTap: true,
          ),
        ),
      );
      final cover = find.byType(BeaconImage);
      final tt = tester.element(cover).tt;
      expect(requestedUrls, [beacon.displayImageUrls.single]);
      expect(tester.getSize(cover), const Size(300, 225));

      final photo = find.descendant(
        of: cover,
        matching: find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == 'TenturaPhoto',
          description: 'TenturaPhoto',
        ),
      );
      final photoCount = photo.evaluate().length;
      final decorations = tester.widgetList<DecoratedBox>(
        find.descendant(of: photo, matching: find.byType(DecoratedBox)),
      );
      final hairlines = [
        for (final box in decorations)
          if (box.decoration case BoxDecoration(
            :final Border border,
          ) when box.position == DecorationPosition.foreground)
            border,
      ];

      await tester.tap(cover);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final gallery = tester.widget<BeaconGalleryViewer>(
        find.byType(BeaconGalleryViewer),
      );
      expect(gallery.initialIndex, 0);
      expect(gallery.beacon.displayImages.single.id, _photoId);
      expect(tester.takeException(), isNull);

      expect(photoCount, 1);
      expect(
        hairlines,
        [Border.all(color: tt.photoHairline)],
        reason: 'The Request photo needs a foreground 1 px inset hairline',
      );
      expect(hairlines.single.top.width, 1);
      expect(hairlines.single.top.strokeAlign, BorderSide.strokeAlignInside);
    },
  );

  testWidgets('a Request photo covers its frame with an upward crop', (
    tester,
  ) async {
    final provider = testPhotoProvider();
    await pumpSurfaceWidget(
      tester,
      TenturaTheme.light(),
      SizedBox(
        width: 300,
        child: BeaconImage(
          beacon: Beacon.empty.copyWith(
            id: _requestId,
            images: [
              const ImageEntity(id: _photoId, width: 400, height: 300),
            ],
          ),
          imageProviderFor: (_) => provider,
        ),
      ),
    );

    final frame = find.byType(BeaconImage);
    final photo = find.descendant(
      of: frame,
      matching: find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == 'TenturaPhoto',
        description: 'TenturaPhoto',
      ),
    );
    final image = tester.widget<Image>(
      find.descendant(of: frame, matching: find.byType(Image)),
    );
    expect(image.image, provider);
    expect(
      (image.fit, image.alignment),
      (BoxFit.cover, const Alignment(0, -0.4)),
    );
    expect(
      find.descendant(of: photo, matching: find.byType(Image)),
      findsOneWidget,
    );
  });
}
