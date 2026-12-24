import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:image/image.dart' as image;
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/tentura_avatar.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/widget/beacon_image_gallery.dart';

import 'support/e2e_test_helpers.dart';

const _requestBands = [(230, 36, 44), (25, 188, 88)];
const _profileBands = [(26, 82, 216), (240, 178, 28)];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a signed-in viewer sees Request and profile photos from the access-checked route',
    (tester) async {
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('private-photos'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      final title = uniqueRequestTitle('Фото запроса');
      final requestId = await createPublishedBeacon(title: title);
      final beacons = GetIt.I<BeaconRepository>();
      await beacons.addImage(
        beaconId: requestId,
        image: _photo('request.jpg', _requestBands),
      );
      final requestImage = (await beacons.fetchBeaconById(
        requestId,
      )).displayImages.single;
      await forwardBeaconTo(
        beaconId: requestId,
        recipientId: fixture.helperUserId,
      );

      final profiles = GetIt.I<ProfileRepositoryPort>();
      final author = await profiles.fetchById(fixture.authorUserId);
      await profiles.update(
        author,
        image: _photo('profile.jpg', _profileBands),
      );
      final profileImage = (await profiles.fetchById(author.id)).image!;

      await logout(tester);
      await loginAs(tester, fixture.helperEmail);
      final settings = GetIt.I<SettingsCubit>();
      final previousLocale = settings.state.localePreference;
      await settings.setLocalePreference(kLocalePreferenceRu);
      addTearDown(() => settings.setLocalePreference(previousLocale));
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();

      await pumpSettleBounded(tester);
      await openRequestFromInbox(tester, requestTitle: title);
      final gallery = find.byType(BeaconImageGallery);
      await pumpUntilVisible(tester, find.text(title).first);
      await _expectDecodedPhoto(tester, gallery, _requestBands, 'Request');
      final requestPhotoUrl = tester
          .widget<BeaconImageGallery>(gallery)
          .beacon
          .displayImageUrls
          .single;

      await goToPath(tester, '$kPathProfileView/${author.id}');
      final avatar = find.descendant(
        of: find.byType(ProfileViewScreen),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is TenturaAvatar &&
              widget.profile.id == author.id &&
              widget.sizeBucket == TenturaAvatarSize.big,
        ),
      );
      await _expectDecodedPhoto(tester, avatar, _profileBands, 'profile');
      final profilePhotoUrl = tester
          .widget<TenturaAvatar>(avatar)
          .profile
          .avatarUrl;

      // Use the URLs supplied by the actual screen models instead of depending
      // on browser-specific Performance Resource Timing entries. The pixel
      // checks above independently prove that both photos reached the UI.
      expect(
        (request: requestPhotoUrl, profile: profilePhotoUrl),
        (
          request:
              '$kServerName/api/v2/images/${author.id}/${requestImage.id}.jpg',
          profile:
              '$kServerName/api/v2/images/${author.id}/${profileImage.id}.jpg',
        ),
        reason: 'Visible uploaded photos must use the application image route',
      );
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

ImageEntity _photo(String filename, List<(int, int, int)> bands) {
  // Both JPEGs have the same dimensions, but distinct, easy-to-sample content.
  final pixels = image.Image(width: 96, height: 64);
  for (final (index, (red, green, blue)) in bands.indexed) {
    image.fillRect(
      pixels,
      x1: 0,
      x2: pixels.width - 1,
      y1: index * 32,
      y2: index * 32 + 31,
      color: image.ColorRgb8(red, green, blue),
    );
  }
  return ImageEntity(fileName: filename, imageBytes: image.encodeJpg(pixels));
}

Future<void> _expectDecodedPhoto(
  WidgetTester tester,
  Finder surface,
  List<(int, int, int)> bands,
  String label,
) {
  final decoded = find.descendant(of: surface, matching: find.byType(RawImage));
  return pumpUntilAsync(
    tester,
    () async {
      for (final widget in tester.widgetList<RawImage>(decoded)) {
        final pixels = widget.image?.clone();
        if (pixels == null) continue;
        try {
          final rgba = await pixels.toByteData();
          if (rgba == null) continue;
          bool hasSample(int row, (int, int, int) color) {
            final offset = (row * pixels.width + pixels.width ~/ 2) * 4;
            final (red, green, blue) = color;
            // Allow small decoder, chroma conversion and resize differences.
            return (rgba.getUint8(offset) - red).abs() <= 20 &&
                (rgba.getUint8(offset + 1) - green).abs() <= 20 &&
                (rgba.getUint8(offset + 2) - blue).abs() <= 20;
          }

          if (hasSample(pixels.height ~/ 4, bands[0]) &&
              hasSample(pixels.height * 3 ~/ 4, bands[1])) {
            return true;
          }
        } finally {
          pixels.dispose();
        }
      }
      return false;
    },
    label: '$label photo with the uploaded JPEG colors',
  );
}
