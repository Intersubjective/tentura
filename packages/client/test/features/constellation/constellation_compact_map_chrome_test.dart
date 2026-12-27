import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_filters.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_forward_tree_overlay_bar.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/field_toolbar_checks.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../forward/support/preapproval_graph_fixture.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/forward_tree_field.dart';

void main() {
  for (final textScale in [1.0, 1.3]) {
    testWidgets('a Russian phone map fits notices, forwarding tools and zoom '
        'actions at $textScale× text size', (tester) async {
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      final sent = <WireSent>[];
      await tester.runAsync(
        () => withRemoteWire(
          {
            'BeaconForwardGraph': graphOnWire(
              beaconId: treeRequest,
              authorId: 'am',
              viewerId: 'ego',
              edges: [
                graphEdgeOnWire(
                  id: 'to-ego',
                  beaconId: treeRequest,
                  authorId: 'am',
                  recipientId: 'ego',
                ),
              ],
            ),
          },
          sent,
          (remote) async {
            await loadBundledBodyFont();
            final realtime = buildTestRealtimeSync();
            final beacons = BeaconRepository(remote, realtime.port);
            final forward = ForwardRepository(remote, beacons, realtime.port);
            addTearDown(() async {
              await forward.dispose();
              await beacons.dispose();
              await realtime.port.dispose();
            });
            final cubit = treeField(forward);
            await cubit.load();
            await pumpConstellationBody(
              tester,
              cubit,
              size: kPhoneSurface,
              textScale: textScale,
              disableAnimations: true,
              stabilizeFieldChrome: false,
              wrapBody: (_) => BlocProvider(
                create: (_) => HomeTabReselectCubit(),
                child: const ConstellationScreen(),
              ),
            );
            await tester.pumpAndSettle();

            final context = tester.element(find.byType(ConstellationScreen));
            expect(MediaQuery.sizeOf(context), kPhoneSurface);
            expect(Localizations.localeOf(context), locale);
            expect(MediaQuery.textScalerOf(context).scale(10), textScale * 10);
            final hint = find.byKey(const Key('constellation.field_hold_hint'));
            final hintCopy = find.descendant(
              of: hint,
              matching: find.text(l10n.constellationFieldHoldHint),
            );
            final ok = find.descendant(
              of: hint,
              matching: find.widgetWithText(TextButton, l10n.buttonOk),
            );
            _expectOnPhone(tester, hint);
            _expectOnPhone(tester, ok);
            expect(tester.getRect(hint).contains(tester.getCenter(ok)), isTrue);
            expect(
              tester.getRect(hint).overlaps(tester.getRect(hintCopy)),
              isTrue,
            );
            _expectUntruncated(tester, hintCopy);
            expect(tester.takeException(), isNull);
            await tester.tap(ok);
            await tester.pumpAndSettle();
            expect(hint, findsNothing);

            cubit
              ..setFilterLocation(LocationFilter.hasLocation)
              ..setFilterIncludeUnspecified(false);
            await tester.pumpAndSettle();
            final emptyCopy = find.text(l10n.constellationEmptyFiltered);
            final clear = find.widgetWithText(
              FilledButton,
              l10n.constellationClearFilters,
            );
            _expectOnPhone(tester, emptyCopy);
            _expectOnPhone(tester, clear);
            _expectUntruncated(tester, emptyCopy);
            expect(tester.takeException(), isNull);
            await tester.tap(clear);
            await tester.pumpAndSettle();
            expect(emptyCopy, findsNothing);

            await cubit.enterForwardTreeMode(beaconId: treeRequest);
            await tester.pumpAndSettle();
            expect(sent.single.operationName, 'BeaconForwardGraph');
            expect(sent.single.variables, {'id': treeRequest});
            final overlay = find.byType(ConstellationForwardTreeOverlayBar);
            final close = find.descendant(of: overlay, matching: closeTree);
            final arrange = find.descendant(
              of: overlay,
              matching: find.widgetWithText(
                TextButton,
                l10n.constellationForwardTreeArrangeAsTree,
              ),
            );
            final arrangeLabel = find.descendant(
              of: arrange,
              matching: find.text(l10n.constellationForwardTreeArrangeAsTree),
            );
            _expectOnPhone(tester, overlay);
            final overlayBounds = tester.getRect(overlay);
            for (final content in [close, arrange, arrangeLabel]) {
              expect(content, findsOneWidget);
              final bounds = tester.getRect(content);
              expect(bounds.isEmpty, isFalse, reason: '$content');
              expect(
                overlayBounds.intersect(bounds),
                bounds,
                reason: '$content must fit inside the forwarding-tree overlay',
              );
            }
            _expectUntruncated(tester, arrangeLabel);
            expect(
              tester.getRect(close).overlaps(tester.getRect(arrange)),
              isFalse,
            );
            expect(tester.takeException(), isNull);
            await tester.tap(close);
            await tester.pumpAndSettle();
            expect(overlay, findsNothing);

            final graph = cubit.graphController;
            for (final (label, zoomingIn) in [
              (l10n.constellationZoomIn, true),
              (l10n.constellationZoomOut, false),
            ]) {
              final before = graph.cameraScale;
              await tester.tap(fieldButton('more'));
              await tester.pumpAndSettle();
              final zoom = find.text(label);
              _expectOnPhone(tester, zoom);
              _expectUntruncated(tester, zoom);
              expect(tester.takeException(), isNull);
              await tester.tap(zoom);
              await tester.pumpAndSettle();
              expect(zoom, findsNothing);
              expect(
                graph.cameraScale,
                zoomingIn ? greaterThan(before) : lessThan(before),
              );
            }
            expect(tester.takeException(), isNull);
          },
          selectResponse: selectGraphEdgeFields,
        ),
      );
    });
  }
}

void _expectOnPhone(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  final bounds = tester.getRect(finder);
  expect(bounds.isEmpty, isFalse, reason: '$finder');
  final screen = Offset.zero & kPhoneSurface;
  expect(
    screen.intersect(bounds),
    bounds,
    reason: '$finder must fit on screen',
  );
}

void _expectUntruncated(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(text);
  expect(
    paragraph.didExceedMaxLines,
    isFalse,
    reason: '$text must not truncate',
  );
}
