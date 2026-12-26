import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'support/forward_screen_wire_harness.dart';
import 'support/forward_transparency_harness.dart';

const _anna = 'Uanna00000001';
const _boris = 'Uboris0000001';
const _vera = 'Uvera00000001';
const _gleb = 'Ugleb00000001';

ForwardScreenWire _wire() => ForwardScreenWire(
  people: [
    wireForwardPerson(_anna, 'Анна Белова', score: 90),
    wireForwardPerson(_boris, 'Борис Гусев', score: 80),
    wireForwardPerson(_vera, 'Вера Ким', score: 70),
    wireForwardPerson(_gleb, 'Глеб Орлов', score: 60),
  ],
);

String? _caption(WidgetTester tester, String id) {
  final caption = find.descendant(
    of: forwardRow(id),
    matching: find.byType(ForwardRecipientCaptionText),
  );
  return caption.evaluate().isEmpty
      ? null
      : tester.widget<ForwardRecipientCaptionText>(caption).caption.text;
}

void main() {
  testWidgets('375x667 RU: rows say who forwarded and what became of mine', (
    tester,
  ) async {
    final wire = _wire()
      ..forwardedByMe(_vera, readAt: DateTime.utc(2026, 12, 6))
      ..edges.addAll([
        wireForwardEdge(
          'Usecond000001',
          'Второй Отправитель',
          _boris,
          createdAt: '2026-12-07T12:00:00Z',
        ),
        wireForwardEdge('Umarina000001', 'Марина Котова', _boris),
        wireForwardEdge('Uhidden000001', null, _gleb),
        wireForwardEdge(forwardViewer.id, 'Jess', _vera),
      ]);
    wire.involvement['forwardedToIds']!.addAll([_boris, _gleb]);
    await wire.run(tester, () async {
      expect(_caption(tester, _anna), isNull);
      expect(_caption(tester, _boris), 'В цепочке · от Марина Котова');
      expect(_caption(tester, _vera), 'В цепочке · от вас, прочитано');
      expect(_caption(tester, _gleb), 'В цепочке', reason: 'hidden sender');
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a graph error leaves the plain mark and a working list', (
    tester,
  ) async {
    final wire = _wire()..errors['BeaconForwardGraph'] = wireCodeError(1100);
    wire.involvement['forwardedToIds'] = [_boris];
    await wire.run(tester, () async {
      expect(wire.sentNamed('BeaconForwardGraph'), isNotEmpty);
      expect(_caption(tester, _boris), 'В цепочке');
      final effects = GetIt.I<UiEffectPort>() as FakeUiEffectPort;
      expect(effects.emitted.whereType<ShowError>(), isEmpty);
      await tester.tap(find.text('Анна Белова'));
      await tester.pumpAndSettle();
      expect(wire.cubit.state.selectedIds, {_anna});
    });
  });

  testWidgets('nobody forwarded: the graph is not asked for', (tester) async {
    final wire = _wire()..forwardedByMe(_vera);
    await wire.run(tester, () async {
      expect(wire.sentNamed('BeaconForwardGraph'), isEmpty);
    });
  });

  testWidgets('a live forward marks the row and keeps the selection', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, () async {
      await tester.tap(find.text('Анна Белова'));
      await tester.pumpAndSettle();
      expect(_caption(tester, _boris), isNull);

      wire.involvement['forwardedToIds'] = [_boris];
      wire.edges.add(
        wireForwardEdge('Umarina000001', 'Марина Котова', _boris),
      );
      wire.realtime.emitChange(
        RealtimeEntityChange(
          kind: RealtimeEntityKind.forward,
          aggregateId: forwardRequestId,
          operation: RealtimeOperation.update,
          source: RealtimeChangeSource.serverInvalidation,
          revision: BigInt.one,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(_caption(tester, _boris), 'В цепочке · от Марина Котова');
      expect(wire.cubit.state.selectedIds, {_anna});
    });
  });

  testWidgets('375x667 RU: «Show path» opens the forward graph', (
    tester,
  ) async {
    final wire = _wire()..forwardedByMe(_vera);
    await wire.run(tester, () async {
      await tester.tap(find.byKey(ForwardRecipientPicker.chainRowKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Показать путь'));
      await tester.pump();
      final effects = GetIt.I<UiEffectPort>() as FakeUiEffectPort;
      expect(
        effects.emitted.whereType<NavigatePush>().single.path,
        '/graph/forwards/$forwardRequestId',
      );
      expect(tester.takeException(), isNull);
    });
  });
}
