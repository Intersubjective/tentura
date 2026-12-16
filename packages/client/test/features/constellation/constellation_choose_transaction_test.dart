import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/util/field_arranging_browser_back_sync.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'fixtures/field_choose_caller.dart';
import 'fixtures/field_selection_home.dart';

void main() {
  final a = ConstellationAnchorTarget.person('am');
  final b = ConstellationAnchorTarget.person('in');
  final c = ConstellationAnchorTarget.beacon('req-ego-1');
  final d = ConstellationAnchorTarget.beacon('req-ego-2');
  final e = ConstellationAnchorTarget.person('sm');

  group('Field selection dismissal during Choose', () {
    for (final arranging in [false, true]) {
      for (final exit in [
        'Escape',
        'browser Back',
        'tab change',
        if (!arranging) 'confirm',
      ]) {
        final outcome = exit == 'confirm'
            ? 'returns both picks'
            : 'cancels without changing caller picks';
        testWidgets(
          '$exit $outcome ${arranging ? 'and restores Arrange targets' : 'with Arrange off'}',
          (tester) async {
            final (:tabs, :selection) = await mountFieldHome(tester);
            final history = FieldArrangingBrowserBackSync(
              pushState: () {},
              back: () {},
              replaceState: () {},
            );
            if (exit == 'browser Back') {
              bindFieldHistory(
                selection,
                history,
                onPop: tester.binding.handlePopRoute,
              );
            }
            if (arranging) {
              selection
                ..enterArranging()
                ..addAll([c, d]);
              await tester.pump();
            }
            final before = selection.state;
            expect(before.arranging, arranging);
            final changes = <ConstellationMultiSelection>[];
            final subscription = selection.stream.listen(changes.add);
            addTearDown(subscription.cancel);
            final caller = {a};
            var completed = false;
            final result = beginFieldChoose(selection, caller).whenComplete(() {
              completed = true;
            });
            await tester.pump();
            expect(pendingFieldPicks(selection), {a});
            final pick = arranging ? e : b;
            selection.toggle(pick);
            await tester.pump();
            expect(pendingFieldPicks(selection), {a, pick});
            expect(selection.state.targets, before.targets);
            expect(caller, {a});
            expect(completed, isFalse, reason: 'toggling is not confirmation');

            switch (exit) {
              case 'Escape':
                expect(selection.escape(), isTrue);
              case 'browser Back':
                expect(history.sentinelPushed, isTrue);
                expect(history.onPopState(), isTrue);
              case 'tab change':
                await switchFieldToWork(tester, tabs);
              case 'confirm':
                confirmFieldChoose(selection);
            }
            await tester.pump();
            expect(completed, isTrue);
            expect(await result, exit == 'confirm' ? equals({a, b}) : isNull);
            expect(caller, {a}, reason: 'Choose must not mutate its input');
            expect(pendingFieldPicks(selection), isNull);
            expect(selection.state, before);
            expect(
              changes.map((state) => state.arranging),
              everyElement(arranging),
            );
            if (exit == 'browser Back') {
              expect(history.sentinelPushed, arranging);
            }
          },
        );
      }
    }
  });
}
