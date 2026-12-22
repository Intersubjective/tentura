import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_presence_cubit.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:web/web.dart' as web;

import '../test/features/constellation/fixtures/constellation_reference_fixture.dart';
import '../test/features/constellation/fixtures/field_status_wire.dart';
import '../test/support/person_row_semantics.dart';

final _bondRow = find.byKey(
  const Key('constellation.text.person_row.$statusBond'),
);

String _browserRowLabel(String name) {
  final node = personRowButton(name);
  final browserNode = web.document.getElementById(
    'flt-semantic-node-${node.id}',
  );
  expect(browserNode, isNotNull, reason: '$name has an exported row');
  return browserNode!.getAttribute('aria-label') ??
      browserNode.textContent ??
      '';
}

Future<void> _withTextView(
  WidgetTester tester,
  Future<void> Function(FieldPresenceWire wire) exercise,
) => withFieldStatus(tester, (cubit, wire, _) async {
  cubit.setViewMode(ConstellationViewMode.text);
  // Subscribe at the fixture boundary to exercise presentation independently
  // of the production route's watch selection.
  final presence = ConstellationPresenceCubit(
    initialWatchIds: const {statusBond, statusContact},
    watchIds: const Stream.empty(),
    repository: PresenceRepository(wire.service),
  );
  try {
    await pumpConstellationBody(
      tester,
      cubit,
      locale: const Locale('en'),
      size: tester.view.physicalSize / tester.view.devicePixelRatio,
      presence: presence,
      disableAnimations: true,
    );
    await tester.ensureVisible(_bondRow);
    await tester.pumpAndSettle();
    await exercise(wire);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await presence.close();
  }
}, browser: true);

Future<void> _receive(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'the browser accessibility label follows a person’s online status',
    (tester) async {
      await _withTextView(tester, (wire) async {
        final before = _browserRowLabel(statusBondName);
        expect(before, contains(statusBondName));
        expect(before, isNot(contains('Online')));
        final contactLabel = _browserRowLabel(statusContactName);
        wire.push(statusBond, 'online');
        await _receive(tester);
        final online = _browserRowLabel(statusBondName);
        expect(_browserRowLabel(statusContactName), contactLabel);
        wire.push(statusBond, 'offline');
        await _receive(tester);
        expect(_browserRowLabel(statusBondName), before);
        expect(online, contains('Online'));
      });
    },
  );

  testWidgets(
    'a person panel opened by touch shows live status without reopening',
    (tester) async {
      await _withTextView(tester, (wire) async {
        await tester.tap(_bondRow, kind: PointerDeviceKind.touch);
        await tester.pumpAndSettle();
        final panel = find.byType(GraphPersonContextPanel);
        final name = find.descendant(
          of: panel,
          matching: find.text(statusBondName),
        );
        final online = find.descendant(
          of: panel,
          matching: find.text('Online'),
        );
        expect(name, findsWidgets);
        expect(online, findsNothing);
        wire.push(statusBond, 'online');
        await _receive(tester);
        final showedOnline = online.evaluate().isNotEmpty;
        expect(name, findsWidgets);
        wire.push(statusBond, 'offline');
        await _receive(tester);
        expect(name, findsWidgets);
        expect(online, findsNothing);
        expect(
          showedOnline,
          isTrue,
          reason: 'The already open panel must display Online',
        );
      });
    },
  );
}
