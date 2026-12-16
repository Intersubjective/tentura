// Run on the full web app, not the standalone backdrop widget harness.
// The production-renderer run uses TENTURA_WEB_E2E_WASM=1.
import 'dart:async';
import 'dart:js_interop';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/domain/util/field_topo_contours.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_topo_backdrop.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart';

@JS('eval')
external JSFunction _evaluate(JSString script);

/// Tee the page console: preserve real console output while collecting the
/// renderer diagnostics that do not necessarily reach Flutter error handlers.
JSFunction _captureConsole() => _evaluate(
  r"""
(() => {
  const messages = [];
  const originals = new Map();
  for (const level of ['debug', 'log', 'info', 'warn', 'error', 'assert']) {
    const original = console[level];
    originals.set(level, original);
    console[level] = (...args) => {
      if (level !== 'assert' || !args[0]) {
        messages.push(args.map(value => String(value)).join(' '));
      }
      Reflect.apply(original, console, args);
    };
  }
  return (restore) => {
    if (restore) {
      for (const [level, original] of originals) console[level] = original;
    }
    return messages.join('\n');
  };
})()
"""
      .toJS,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the web Field changes every contour band and exits cleanly', (
    tester,
  ) async {
    final backdropWasEnabled = ConstellationFieldTopoBackdrop.enabled;
    final drainedExceptions = e2eDrainExceptions;
    addTearDown(() {
      ConstellationFieldTopoBackdrop.enabled = backdropWasEnabled;
      e2eDrainExceptions = drainedExceptions;
      tester.view.resetPhysicalSize();
    });
    ConstellationFieldTopoBackdrop.enabled = true;
    e2eDrainExceptions = false;
    tester.view.physicalSize =
        const Size(375, 667) * tester.view.devicePixelRatio;

    final failures = <Object>[];
    final console = _captureConsole();
    final onError = FlutterError.onError;
    final dispatcher = PlatformDispatcher.instance;
    final platformOnError = dispatcher.onError;
    dispatcher.onError = (error, stack) {
      failures.add(error);
      return true;
    };
    // Keep each original exception rather than the binding's aggregate
    // "multiple exceptions" message, so release failures remain diagnosable.
    FlutterError.onError = (details) => failures.add(details.exception);
    try {
      await launchApp(app.main);
      await pumpBounded(tester);
      final fixture = await bootstrapWitnessFixture(
        runId: uniqueRunId('field-backdrop'),
      );
      await loginAs(tester, fixture.eveEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceRu);
      await openConstellation(tester);
      await setConstellationViewMode(tester, ConstellationViewMode.map);

      final camera = readConstellationCubit(tester).graphController;
      final backdrop = find.byKey(ConstellationFieldTopoBackdrop.backdropKey);
      FieldTopoBackdropPainter? painter() => backdrop.evaluate().isEmpty
          ? null
          : tester.widget<CustomPaint>(backdrop).painter!
                as FieldTopoBackdropPainter;

      String? renderer;
      for (final (scale, band) in const [
        (0.15, FieldTopoBand.hidden),
        (0.30, FieldTopoBand.overview),
        (0.60, FieldTopoBand.district),
        (1.00, FieldTopoBand.close),
        (2.00, FieldTopoBand.deep),
      ]) {
        runZonedGuarded(
          () => camera.zoomBy(scale / camera.cameraScale),
          (error, _) => failures.add(error),
        );
        await pumpUntil(
          tester,
          () {
            final painted = painter();
            return painted?.band == band &&
                (painted!.shader != null) == band.isVisible;
          },
          label: '${band.name} backdrop painted',
        );
        if (renderer == null && band.isVisible) {
          final shader = painter()!.shader!;
          const skwasm = bool.fromEnvironment('FLUTTER_WEB_USE_SKWASM');
          renderer =
              '${skwasm ? 'Skwasm' : 'CanvasKit'} (${shader.runtimeType})';
          debugPrint('[field backdrop] renderer=$renderer');
        }
      }

      await logout(tester);
      await pumpBounded(tester);
      expect(backdrop, findsNothing);
      final exitError = tester.takeException();
      final consoleOutput = (console.callAsFunction()! as JSString).toDart;
      expect(
        consoleOutput,
        isNot(
          contains('Cannot dispose an image that has already been disposed'),
        ),
        reason: 'renderer=$renderer; no double disposal in the browser console',
      );
      expect(
        [...failures, if (exitError != null) exitError],
        isEmpty,
        reason: 'renderer=$renderer; no Flutter errors during zoom or exit',
      );
    } finally {
      FlutterError.onError = onError;
      dispatcher.onError = platformOnError;
      console.callAsFunction(null, true.toJS);
    }
  });
}
