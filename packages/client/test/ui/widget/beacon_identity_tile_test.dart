import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

const _image = ImageEntity(id: 'img-1', authorId: 'author-1');

Beacon _beacon({
  String? primaryNeedSlug,
  Set<String> needs = const {},
  List<ImageEntity> images = const [],
  String? coverImageId,
  BeaconCoverSource coverSource = BeaconCoverSource.photo,
  bool canReadContent = true,
}) => Beacon.empty.copyWith(
  id: 'beacon-1',
  title: 'Bring a van on Friday',
  author: const Profile(id: 'author-1'),
  images: images,
  coverImageId: coverImageId,
  coverSource: coverSource,
  canReadContent: canReadContent,
);

Future<void> _pump(
  WidgetTester tester,
  Beacon beacon, {
  double size = 40,
  Brightness brightness = Brightness.light,
}) => tester.pumpWidget(
  MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    theme: brightness == Brightness.light
        ? TenturaTheme.light()
        : TenturaTheme.dark(),
    home: TenturaResponsiveScope(
      child: Scaffold(
        body: Center(
          child: BeaconIdentityTile(beacon: beacon, size: size),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('photo identity renders the cover image', (tester) async {
    await _pump(
      tester,
      _beacon(images: const [_image], coverImageId: 'img-1'),
    );

    expect(find.byType(Image), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
    expect(find.byIcon(Icons.campaign_outlined), findsNothing);
  });

  testWidgets('an old category draws the neutral glyph', (tester) async {
    await _pump(
      tester,
      _beacon(
        needs: const {'transport'},
        primaryNeedSlug: 'transport',
        coverSource: BeaconCoverSource.symbol,
      ),
    );

    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
    expect(find.byIcon(Icons.directions_car_rounded), findsNothing);
    expect(find.byIcon(Icons.campaign_outlined), findsOneWidget);
  });

  testWidgets('a chosen icon and color are drawn instead of a category', (
    tester,
  ) async {
    await _pump(
      tester,
      _beacon(
        needs: const {'transport'},
        primaryNeedSlug: 'transport',
        coverSource: BeaconCoverSource.symbol,
      ).copyWith(heroIcon: CoverIcon.heart, heroColor: CoverColor.green),
    );

    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(find.byIcon(Icons.campaign_outlined), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
  });

  testWidgets('an unreadable request never shows its chosen icon', (
    tester,
  ) async {
    await _pump(
      tester,
      _beacon(canReadContent: false).copyWith(heroIcon: CoverIcon.heart),
    );
    expect(find.byIcon(Icons.favorite), findsNothing);
    expect(find.byIcon(Icons.campaign_outlined), findsOneWidget);

    // The same choice on a readable one is what stays hidden above.
    await _pump(tester, _beacon().copyWith(heroIcon: CoverIcon.heart));
    expect(find.byIcon(Icons.favorite), findsOneWidget);
  });

  testWidgets('neutral identity renders the campaign glyph', (tester) async {
    await _pump(tester, _beacon());

    expect(find.byIcon(Icons.campaign_outlined), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
  });

  testWidgets('an unreadable request never shows photo or capability', (
    tester,
  ) async {
    await _pump(
      tester,
      _beacon(
        images: const [_image],
        coverImageId: 'img-1',
        needs: const {'transport'},
        primaryNeedSlug: 'transport',
        canReadContent: false,
      ),
    );

    expect(find.byIcon(Icons.campaign_outlined), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('a failed cover image degrades to the chosen icon', (
    tester,
  ) async {
    await _pump(
      tester,
      _beacon(
        images: const [_image],
        coverImageId: 'img-1',
        needs: const {'housing'},
        primaryNeedSlug: 'housing',
      ).copyWith(heroIcon: CoverIcon.heart, heroColor: CoverColor.green),
    );

    final imageWidget = tester.widget<Image>(find.byType(Image));
    final fallback = imageWidget.errorBuilder!(
      tester.element(find.byType(Image)),
      Exception('offline'),
      null,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: TenturaResponsiveScope(
          child: Center(child: SizedBox.square(dimension: 40, child: fallback)),
        ),
      ),
    );
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
      ),
      findsNothing,
    );
  });

  testWidgets('a failed cover image with no primary degrades to neutral', (
    tester,
  ) async {
    await _pump(
      tester,
      _beacon(images: const [_image], coverImageId: 'img-1'),
    );

    final imageWidget = tester.widget<Image>(find.byType(Image));
    final fallback = imageWidget.errorBuilder!(
      tester.element(find.byType(Image)),
      Exception('offline'),
      null,
    );

    expect(
      fallback,
      isNot(
        predicate<Widget>(
          (w) => w.runtimeType.toString() == 'TenturaCapabilityGlyph',
        ),
      ),
    );
    await tester.pumpWidget(MaterialApp(home: fallback));
    expect(find.byIcon(Icons.campaign_outlined), findsOneWidget);
  });

  group('frame geometry is identical across identity branches', () {
    for (final size in <double>[32, 40, 56]) {
      testWidgets('exactly ${size.toInt()}x${size.toInt()}', (tester) async {
        for (final beacon in <Beacon>[
          _beacon(images: const [_image], coverImageId: 'img-1'),
          _beacon(needs: const {'transport'}, primaryNeedSlug: 'transport'),
          _beacon(),
        ]) {
          await _pump(tester, beacon, size: size);
          final box = tester.getSize(find.byType(TenturaIdentityTileFrame));
          expect(box.width, size);
          expect(box.height, size);
        }
      });
    }
  });

  testWidgets('semantics name the title and no category', (tester) async {
    final handle = tester.ensureSemantics();

    await _pump(
      tester,
      _beacon(needs: const {'transport'}, primaryNeedSlug: 'transport'),
    );
    expect(find.bySemanticsLabel('Bring a van on Friday'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp('transport|транспорт', caseSensitive: false),
      ),
      findsNothing,
    );

    handle.dispose();
  });
}
