@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'fixtures/constellation_reference_fixture.dart';
import 'fixtures/constellation_list_surface_fixture.dart';
import 'fixtures/floating_field_test_harness.dart';

void main() {
  group(floatingFieldTestGroup, () {
    for (final (size, brightness) in [
      for (final size in [kPhoneSurface, const Size(390, 844)])
        for (final brightness in Brightness.values) (size, brightness),
    ]) {
      testWidgets(
        'RU phone keeps the minimap and hold hint usable at 130% text (${brightness.name}, ${size.width.toInt()} px)',
        (tester) async {
          final sent = <WireSent>[];
          await withRemoteWire(
            {
              'ConstellationFieldFetch': constellationFieldWire(
                now: DateTime.utc(2026, 11, 6),
                viewerId: kRefEgo.id,
                contacts: const {'am': 'Анна', 'in': 'Иван'},
                phantoms: const [],
              ),
            },
            sent,
            (remote) async {
              final store = ConstellationStoreFixture(
                ConstellationRepository(remote),
                accountId: kRefEgo.id,
              );
              final cubit = store.createCubit(viewer: kRefEgo);
              try {
                final loaded = cubit.stream.firstWhere(
                  (s) => s.status is StateIsSuccess,
                );
                unawaited(cubit.load());
                await tester.runAsync(
                  () => loaded.timeout(const Duration(seconds: 10)),
                );
                expect(
                  sent.map((request) => request.operationName),
                  contains('ConstellationFieldFetch'),
                );
                await pumpConstellationBody(
                  tester,
                  cubit,
                  size: size,
                  locale: const Locale('ru'),
                  textScaler: const TextScaler.linear(1.3),
                  theme: floatingFieldTheme(brightness),
                  arrangeV2Enabled: true,
                  disableAnimations: true,
                  stabilizeFieldChrome: false,
                );
                final graph = cubit.graphController;
                graph.zoomBy(1.2 / graph.cameraScale);
                graph.jumpToPosition(
                  graph.viewportLocalToScene(Offset.zero) +
                      const Offset(2400, 1800),
                );
                await tester.pumpAndSettle();
                final minimap = find.byKey(
                  const Key('constellation.minimap'),
                );
                await tester.tap(
                  find.byKey(const Key('constellation.minimap.toggle')),
                );
                await tester.pumpAndSettle();
                expect(minimap, findsOneWidget);

                final hint = find.byKey(
                  const Key('constellation.field_hold_hint'),
                );
                final notice = noticeForKey('constellation.field_hold_hint');
                final context = tester.element(hint);
                expect(MediaQuery.sizeOf(context), size);
                expect(MediaQuery.textScalerOf(context).scale(10), 13);
                final l10n = L10n.of(context)!;
                final text = find.descendant(
                  of: hint,
                  matching: find.text(l10n.constellationFieldHoldHint),
                );
                final dismiss = find.descendant(
                  of: hint,
                  matching: find.text(l10n.buttonOk),
                );
                final noticeMessages = tester
                    .widgetList<TenturaNotice>(notice)
                    .map((widget) => widget.message)
                    .toList();
                final noticeActions = find
                    .descendant(of: notice, matching: dismiss)
                    .evaluate()
                    .length;
                final messageColor = paintedFieldTextStyle(tester, text).color;
                final dismissColor = paintedFieldTextStyle(
                  tester,
                  dismiss,
                ).color;
                final muted = context.tt.textMuted;
                final primary = Theme.of(context).colorScheme.primary;
                expect(tester.takeException(), isNull);
                expect(
                  cubit.state.visibility.fieldHoldHintDismissed,
                  isFalse,
                );

                await tester.tap(dismiss);
                await tester.pumpAndSettle();
                expect(cubit.state.visibility.fieldHoldHintDismissed, isTrue);
                expect(hint, findsNothing);
                expect(tester.takeException(), isNull);

                expect(messageColor, muted);
                expect(dismissColor, primary);
                expect(
                  noticeMessages,
                  [l10n.constellationFieldHoldHint],
                  reason:
                      'TenturaNotice renders the hint copy, not just a wrapper around the old banner',
                );
                expect(
                  noticeActions,
                  1,
                  reason: 'The notice contains the OK action',
                );
              } finally {
                await tester.pumpWidget(const SizedBox.shrink());
                await tester.pump();
                await cubit.close();
              }
            },
          );
        },
      );
    }
  });
}
