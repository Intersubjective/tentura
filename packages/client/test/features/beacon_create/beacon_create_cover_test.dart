import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_identity.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'fake_beacon_ports.dart';

ImagePicked _picked(String fileName) => ImagePicked(
  bytes: Uint8List.fromList([1, 2, 3]),
  fileName: fileName,
);

const _serverA = ImageEntity(id: 'srv-a', authorId: 'author-1');
const _serverB = ImageEntity(id: 'srv-b', authorId: 'author-1');

void main() {
  late FakeBeaconWritePort write;
  late FakeBeaconImagePort images;
  late FakeUiEffectPort effects;
  late BeaconCreateCubit cubit;

  BeaconCreateCubit build() {
    final created = BeaconCreateCubit(
      beaconCreateCase: buildBeaconCreateCase(
        beacons: write,
        images: images,
      ),
      effects: effects,
    );
    addTearDown(created.close);
    return created;
  }

  /// Loads an open beacon so the cubit holds server-identified images, the way
  /// the edit flow does.
  Future<void> seedServerImages(
    List<ImageEntity> seeded, {
    required String coverKey,
    Set<String> needs = const {},
  }) async {
    write.beacon = Beacon.empty.copyWith(
      id: 'b-1',
      status: BeaconStatus.open,
      needs: needs,
      primaryNeedSlug: needs.isEmpty ? null : needs.first,
      images: seeded,
      coverImageId: coverKey,
    );
    await cubit.loadEdit('b-1');
  }

  setUp(() {
    write = FakeBeaconWritePort();
    images = FakeBeaconImagePort();
    effects = FakeUiEffectPort();
    cubit = build();
  });

  test(
    'editing and resetting the fallback retains the selected photo',
    () async {
      images.picked = [_picked('a.jpg')];
      await cubit.pickImages();
      final key = cubit.state.coverKey;
      cubit.setCover(icon: CoverIcon.heart, color: CoverColor.green);
      expect(cubit.state.coverPreview.identity, isA<BeaconIdentityPhoto>());
      expect(cubit.state.coverKey, key);
      expect(cubit.state.coverPreview.heroIcon, CoverIcon.heart);
      expect(cubit.state.coverPreview.heroColor, CoverColor.green);
      cubit.setCover(icon: null, color: null);
      expect(cubit.state.coverKey, key);
      expect(cubit.state.coverPreview.identity, isA<BeaconIdentityPhoto>());
      expect(cubit.state.coverPreview.heroIcon, isNull);
      expect(cubit.state.coverPreview.heroColor, isNull);
    },
  );

  group('cover selection among photos', () {
    test(
      'the first picked image becomes the cover, later ones do not',
      () async {
        images.picked = [_picked('a.jpg')];
        await cubit.pickImages();
        final first = cubit.state.coverKey;

        images.picked = [_picked('b.jpg')];
        await cubit.pickImages();

        expect(cubit.state.coverKey, first);
        expect(cubit.state.images, hasLength(2));
      },
    );

    test('picking from the cover block selects the new photo', () async {
      images.picked = [_picked('a.jpg')];
      await cubit.pickImages();
      cubit.setCover(icon: CoverIcon.gear, color: CoverColor.yellow);

      images.picked = [_picked('b.jpg')];
      await cubit.pickCoverPhoto();

      expect(cubit.state.coverKey, cubit.state.images.last.key);
      expect(cubit.state.coverSource, BeaconCoverSource.photo);
    });

    test('picking a new cover photo clears an existing thumb', () async {
      images.bytes = Uint8List.fromList([4, 5, 6]);
      await seedServerImages([_serverA, _serverB], coverKey: 'srv-a');
      await cubit.adjustCoverCrop(FakeImageCropUi(result: _picked('crop.jpg')));
      expect(cubit.state.coverThumb, isNotNull);

      images.picked = [_picked('c.jpg')];
      await cubit.pickCoverPhoto();

      expect(cubit.state.coverThumb, isNull);
      expect(cubit.state.coverKey, isNot(cubit.state.images.first.key));
    });

    test('reordering images retains the cover thumb', () async {
      images.bytes = Uint8List.fromList([4, 5, 6]);
      await seedServerImages([_serverA, _serverB], coverKey: 'srv-b');
      await cubit.adjustCoverCrop(FakeImageCropUi(result: _picked('crop.jpg')));
      final thumb = cubit.state.coverThumb;

      cubit.reorderImages(1, 0);

      expect(cubit.state.coverThumb, thumb);
      expect(cubit.state.coverKey, 'srv-b');
    });

    test('an unknown key cannot be selected as cover', () async {
      images.picked = [_picked('a.jpg')];
      await cubit.pickImages();
      final selected = cubit.state.coverKey;

      cubit.setCoverImageKey('nope');

      expect(cubit.state.coverKey, selected);
    });

    test(
      'deleting the cover selects the first remaining by list order',
      () async {
        await seedServerImages([_serverA, _serverB], coverKey: 'srv-b');

        cubit.removeImage(1);

        expect(cubit.state.coverKey, 'srv-a');
      },
    );

    test(
      'deleting the last image clears the key but keeps preference',
      () async {
        await seedServerImages([_serverA], coverKey: 'srv-a');

        cubit.removeImage(0);

        expect(cubit.state.coverKey, isNull);
        expect(cubit.state.coverSource, BeaconCoverSource.photo);
      },
    );

    test('reordering changes order, not the cover identity', () async {
      await seedServerImages([_serverA, _serverB], coverKey: 'srv-b');

      cubit.reorderImages(1, 0);

      expect(cubit.state.images.map((e) => e.id), ['srv-b', 'srv-a']);
      expect(cubit.state.coverKey, 'srv-b');
    });
  });

  group('cover crop', () {
    test(
      'adjust stores thumb only; gallery and cover key stay unchanged',
      () async {
        images.bytes = Uint8List.fromList([4, 5, 6]);
        await seedServerImages([_serverA, _serverB], coverKey: 'srv-a');

        await cubit.adjustCoverCrop(
          FakeImageCropUi(result: _picked('crop.jpg')),
        );

        expect(cubit.state.images.map((e) => e.id), ['srv-a', 'srv-b']);
        expect(cubit.state.coverKey, 'srv-a');
        expect(cubit.state.coverThumb, isNotNull);
        expect(cubit.state.coverThumb!.fileName, 'crop.jpg');
        expect(images.fetchedUrls, hasLength(1));
      },
    );

    test('cancelling preserves images, cover, thumb, and preference', () async {
      await seedServerImages([_serverA, _serverB], coverKey: 'srv-a');

      await cubit.adjustCoverCrop(FakeImageCropUi());

      expect(cubit.state.images.map((e) => e.id), ['srv-a', 'srv-b']);
      expect(cubit.state.coverKey, 'srv-a');
      expect(cubit.state.coverThumb, isNull);
      expect(cubit.state.coverSource, BeaconCoverSource.photo);
    });

    test(
      'a byte fetch failure surfaces an error and changes nothing',
      () async {
        images.fetchError = Exception('offline');
        await seedServerImages([_serverA], coverKey: 'srv-a');

        await cubit.adjustCoverCrop(FakeImageCropUi(result: _picked('c.jpg')));

        expect(effects.emitted.whereType<ShowError>(), hasLength(1));
        expect(cubit.state.images.map((e) => e.id), ['srv-a']);
        expect(cubit.state.coverKey, 'srv-a');
        expect(cubit.state.coverThumb, isNull);
      },
    );

    test('there is nothing to crop without a selected cover', () async {
      final cropUi = FakeImageCropUi(result: _picked('c.jpg'));

      await cubit.adjustCoverCrop(cropUi);

      expect(cropUi.calls, 0);
      expect(effects.emitted, isEmpty);
    });
  });

  group('server round trips', () {
    test(
      'an edit ignores legacy categories and keeps the selected photo',
      () async {
        write.beacon = Beacon.empty.copyWith(
          id: 'b-1',
          status: BeaconStatus.open,
          needs: {'transport'},
          primaryNeedSlug: 'transport',
          images: const [_serverA, _serverB],
          coverImageId: 'srv-b',
          coverSource: BeaconCoverSource.symbol,
        );

        await cubit.loadEdit('b-1');

        expect(cubit.state.heroIcon, isNull);
        expect(cubit.state.heroColor, isNull);
        expect(cubit.state.coverKey, 'srv-b');
        expect(cubit.state.coverPreview.identity, isA<BeaconIdentityPhoto>());
        expect(cubit.state.initialServerImageIds, {'srv-a', 'srv-b'});
      },
    );

    test('a draft save replaces local keys with published ids', () async {
      write.stageIds.addAll(['srv-1', 'srv-2']);
      images.picked = [_picked('a.jpg'), _picked('b.jpg')];
      await cubit.pickImages();
      cubit.setTitle('Move a piano');

      await cubit.ensureDraft(context: '');

      expect(cubit.state.draftId, 'server-beacon');
      expect(cubit.state.images.map((e) => e.id), ['srv-1', 'srv-2']);
      expect(cubit.state.coverKey, 'srv-1');
      expect(write.setMediaCalls.single.coverImageId, 'srv-1');
    });

    test('a failed save keeps the beacon id and staged progress', () async {
      write
        ..stageIds.add('srv-1')
        ..failStageAtCall = 1;
      images.picked = [_picked('a.jpg'), _picked('b.jpg')];
      await cubit.pickImages();
      cubit.setTitle('Move a piano');

      await cubit.ensureDraft(context: '');

      expect(effects.emitted.whereType<ShowError>(), hasLength(1));
      expect(cubit.state.draftId, 'server-beacon');
      expect(cubit.state.images.map((e) => e.id), ['srv-1', '']);
      expect(cubit.state.coverKey, 'srv-1');
    });
  });
}
