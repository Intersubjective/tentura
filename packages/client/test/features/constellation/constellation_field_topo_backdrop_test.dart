// The Field's topographic backdrop (#1022): a static, world-anchored tile of
// contour lines painted under the tag hulls. It repaints only when the LOD
// band or the theme changes, never while the camera is idle or moves within
// a band.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/util/field_topo_contours.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_topo_backdrop.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_hull_layer.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/phone_surface.dart';

class _Camera extends ChangeNotifier {
  double scale = 1;

  void zoomTo(double value) {
    scale = value;
    notifyListeners();
  }
}

/// Observes the actual renderer's image handles, including the native
/// caller-owned handles that can leak even when every shader is disposed.
class _ImageLifetimes {
  _ImageLifetimes() {
    final onCreate = ui.Image.onCreate;
    final onDispose = ui.Image.onDispose;
    ui.Image.onCreate = (image) {
      onCreate?.call(image);
      created.add(image);
    };
    ui.Image.onDispose = (image) {
      onDispose?.call(image);
      released.add(image);
    };
    addTearDown(() {
      ui.Image.onCreate = onCreate;
      ui.Image.onDispose = onDispose;
    });
  }

  final created = <ui.Image>[];
  final released = <ui.Image>[];
}

Color _expectedContour(ThemeData theme) => Color.lerp(
  theme.colorScheme.surface,
  theme.colorScheme.onSurface,
  theme.brightness == Brightness.dark ? 0.065 : 0.08,
)!;

Finder get _backdrop => find.byKey(ConstellationFieldTopoBackdrop.backdropKey);

FieldTopoBackdropPainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_backdrop).painter! as FieldTopoBackdropPainter;

ConstellationFieldTopoBackdropState _state(WidgetTester tester) =>
    tester.state<ConstellationFieldTopoBackdropState>(
      find.byType(ConstellationFieldTopoBackdrop),
    );

/// Lets the sliced generation and the async tile bake finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 400; i++) {
    if (_state(tester).debugIsSettled) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(_state(tester).debugIsSettled, isTrue, reason: 'backdrop settled');
  await tester.pump();
}

Widget _host(_Camera camera, ThemeData theme) => MaterialApp(
  theme: theme,
  home: Scaffold(
    body: SizedBox(
      width: 800,
      height: 600,
      child: ConstellationFieldTopoBackdrop(
        camera: camera,
        cameraScale: () => camera.scale,
      ),
    ),
  ),
);

void main() {
  // Read before any setUp runs: the value flutter_test_config.dart left.
  final enabledByDefault = ConstellationFieldTopoBackdrop.enabled;

  setUp(() {
    ConstellationFieldTopoBackdrop.enabled = true;
  });

  tearDown(() {
    ConstellationFieldTopoBackdrop.enabled = false;
  });

  test('is disabled by default under the test binding', () {
    expect(enabledByDefault, isFalse);
  });

  testWidgets('a disabled backdrop leaves the Field as it was', (
    tester,
  ) async {
    ConstellationFieldTopoBackdrop.enabled = false;
    await mountTagLensBody(tester);
    await settleTagLensBody(tester);
    expect(find.byType(ConstellationFieldTopoBackdrop), findsNothing);
  });

  group('standalone backdrop', () {
    testWidgets('shows the plain surface until the tile is ready', (
      tester,
    ) async {
      final camera = _Camera();
      await tester.pumpWidget(_host(camera, TenturaTheme.light()));
      expect(_painter(tester).shader, isNull, reason: 'nothing drawn yet');

      await _settle(tester);
      final painter = _painter(tester);
      expect(painter.shader, isNotNull);
      expect(painter.band, FieldTopoBand.close);
      expect(
        painter.color,
        _expectedContour(TenturaTheme.light()),
      );
      expect(
        tester.renderObject(_backdrop),
        paints..rect(rect: Offset.zero & const Size(800, 600)),
      );
    });

    testWidgets('no repaint while the camera is idle or within a band', (
      tester,
    ) async {
      final camera = _Camera();
      await tester.pumpWidget(_host(camera, TenturaTheme.light()));
      await _settle(tester);
      final bakes = ConstellationFieldTopoBackdrop.debugBakeCount;
      final paints = ConstellationFieldTopoBackdrop.debugPaintCount;

      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(ConstellationFieldTopoBackdrop.debugPaintCount, paints);

      // Zooming inside the close band changes nothing for the backdrop.
      camera.zoomTo(1.2);
      await tester.pump();
      camera.zoomTo(1.5);
      await tester.pump();
      expect(ConstellationFieldTopoBackdrop.debugPaintCount, paints);
      expect(ConstellationFieldTopoBackdrop.debugBakeCount, bakes);
      expect(_painter(tester).band, FieldTopoBand.close);
      final painter = _painter(tester);
      expect(painter.shouldRepaint(painter), isFalse);
    });

    testWidgets('a band change swaps the tile once, without a blank frame', (
      tester,
    ) async {
      final camera = _Camera();
      await tester.pumpWidget(_host(camera, TenturaTheme.light()));
      await _settle(tester);
      final closeShader = _painter(tester).shader;

      camera.zoomTo(0.6);
      await tester.pump();
      // Until the district tile is baked the close one stays up.
      expect(_painter(tester).shader, isNotNull);

      await _settle(tester);
      expect(_painter(tester).band, FieldTopoBand.district);
      expect(_painter(tester).shader, isNot(same(closeShader)));

      final paints = ConstellationFieldTopoBackdrop.debugPaintCount;
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(ConstellationFieldTopoBackdrop.debugPaintCount, paints);
    });

    // Run on Chrome as well as the VM. CanvasKit transfers image ownership
    // to ImageShader and asserts if the cache disposes the same handle again.
    testWidgets('evicts zoom tiles and releases the remaining tiles on exit', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final images = _ImageLifetimes();
      final camera = _Camera();
      addTearDown(camera.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: ConstellationFieldTopoBackdrop(
            camera: camera,
            cameraScale: () => camera.scale,
          ),
        ),
      );
      await _settle(tester);
      final initial = _painter(tester).shader!;
      camera.zoomTo(0.6);
      await _settle(tester);
      expect(_painter(tester).band, FieldTopoBand.district);
      final district = _painter(tester).shader!;
      expect(district, isNot(same(initial)));
      expect(initial.debugDisposed, isFalse, reason: 'cache still has room');

      final evictionErrors = <Object>[];
      // Eviction runs in the asynchronous bake, outside Flutter's frame
      // error handler. Keep any error so the failure identifies its cause.
      runZonedGuarded(
        () => camera.zoomTo(0.3),
        (error, _) => evictionErrors.add(error),
      );
      await _settle(tester);
      expect(_painter(tester).band, FieldTopoBand.overview);
      expect(initial.debugDisposed, isTrue);
      final last = _painter(tester).shader!;
      expect(last, isNot(same(district)));
      expect(district.debugDisposed, isFalse);
      expect(last.debugDisposed, isFalse);
      expect(images.created, hasLength(3));
      expect(images.released, [same(images.created.first)]);
      await tester.pumpWidget(const SizedBox.shrink());
      final exitError = tester.takeException();
      expect(
        [...evictionErrors, if (exitError != null) exitError],
        isEmpty,
        reason: 'no exceptions during eviction or Field exit',
      );
      expect(district.debugDisposed, isTrue);
      expect(last.debugDisposed, isTrue);
      expect(images.released, unorderedEquals(images.created.map(same)));
    });

    testWidgets('unmount during a tile bake releases the late image once', (
      tester,
    ) async {
      final camera = _Camera()..scale = 0.15;
      addTearDown(camera.dispose);
      await tester.pumpWidget(
        Builder(builder: (_) => _host(camera, TenturaTheme.light())),
      );
      // Warm the shared contour generator without baking in the hidden band.
      await _settle(tester);
      expect(_painter(tester).shader, isNull);
      final state = _state(tester);
      final before = ConstellationFieldTopoBackdrop.debugBakeCount;
      final images = _ImageLifetimes();

      await tester.pumpWidget(
        Builder(
          builder: (_) {
            // Start the bake and remove the child in the same frame so even
            // a renderer with a fast toImage cannot publish the result first.
            camera.zoomTo(1);
            expect(ConstellationFieldTopoBackdrop.debugBakeCount, before);
            return const SizedBox.shrink();
          },
        ),
      );
      expect(state.mounted, isFalse);
      final paints = ConstellationFieldTopoBackdrop.debugPaintCount;
      for (var i = 0; i < 400; i++) {
        if (ConstellationFieldTopoBackdrop.debugBakeCount > before) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(ConstellationFieldTopoBackdrop.debugBakeCount, before + 1);
      expect(images.created, hasLength(1));
      expect(images.released, [same(images.created.single)]);
      expect(_backdrop, findsNothing);
      expect(ConstellationFieldTopoBackdrop.debugPaintCount, paints);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fades out at far overview zoom', (tester) async {
      final camera = _Camera()..scale = 0.15;
      await tester.pumpWidget(_host(camera, TenturaTheme.light()));
      await _settle(tester);
      expect(_painter(tester).band, FieldTopoBand.hidden);
      expect(_painter(tester).shader, isNull);

      camera.zoomTo(0.3);
      await _settle(tester);
      expect(_painter(tester).band, FieldTopoBand.overview);
      expect(_painter(tester).shader, isNotNull);
    });

    testWidgets('a theme switch recolours at once without a rebake', (
      tester,
    ) async {
      final camera = _Camera();
      await tester.pumpWidget(_host(camera, TenturaTheme.light()));
      await _settle(tester);
      final bakes = ConstellationFieldTopoBackdrop.debugBakeCount;
      final paints = ConstellationFieldTopoBackdrop.debugPaintCount;
      final shader = _painter(tester).shader;

      await tester.pumpWidget(_host(camera, TenturaTheme.dark()));
      await tester.pumpAndSettle();

      expect(_painter(tester).color, _expectedContour(TenturaTheme.dark()));
      expect(_painter(tester).shader, same(shader));
      expect(ConstellationFieldTopoBackdrop.debugBakeCount, bakes);
      expect(
        ConstellationFieldTopoBackdrop.debugPaintCount,
        greaterThan(paints),
      );
    });
  });

  group('on the Field', () {
    testWidgets('sits in the scene below the tag hull layer', (tester) async {
      final m = await mountTagLensBody(tester);
      m.lens.toggleOwn(tagLensGarden.id);
      await settleTagLensBody(tester);
      await _settle(tester);

      expect(_backdrop, findsOneWidget);
      // Inside the graph scene: it moves and scales with the camera.
      expect(
        find.ancestor(
          of: _backdrop,
          matching: find.byWidgetPredicate((w) => w is GraphView),
        ),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: _backdrop,
          matching: find.byWidgetPredicate((w) => w is InteractiveViewer),
        ),
        findsOneWidget,
        reason: 'inside the transformed scene, not a screen-fixed layer',
      );

      final order = <RenderObject, int>{};
      void visit(RenderObject object) {
        order[object] = order.length;
        object.visitChildren(visit);
      }

      visit(tester.binding.renderViews.single);
      final backdropAt = order[tester.renderObject(_backdrop)]!;
      final hullAt =
          order[tester.renderObject(
            find.byKey(ConstellationTagHullLayer.hullKey(tagLensGarden.id)),
          )]!;
      expect(backdropAt, lessThan(hullAt), reason: 'painted under the hulls');
    });

    testWidgets('follows the camera band of the Field controller', (
      tester,
    ) async {
      final m = await mountTagLensBody(tester);
      await settleTagLensBody(tester);
      await _settle(tester);
      final controller = m.field.graphController;
      expect(
        _painter(tester).band,
        fieldTopoBandForZoom(controller.cameraScale),
      );
      controller.zoomBy(0.3 / controller.cameraScale);
      await tester.pump();
      await _settle(tester);
      expect(
        _painter(tester).band,
        fieldTopoBandForZoom(controller.cameraScale),
      );
    });
  });
}
