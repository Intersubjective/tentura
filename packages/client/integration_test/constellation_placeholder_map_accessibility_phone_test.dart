import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart';

// Run with BROWSER_DIMENSION=375x806 for a 375x667 Chrome content viewport.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a browser click on the default Field map opens the named person panel',
    (tester) async {
      final email = '${uniqueRunId('map-accessibility')}@test.tentura.local';
      await launchRussianPhone(tester, email);
      const name = 'Анна Соседка';
      final id = await createPhonePlaceholder(email: email, name: name);
      final boris = await createPhonePlaceholder(
        email: email,
        name: 'Борис Сосед',
        x: 1.26,
      );
      final clara = await createPhonePlaceholder(
        email: email,
        name: 'Клара Соседка',
        x: 1.24,
      );
      await openRussianPhoneField(tester);

      final cubit = readConstellationCubit(tester);
      expect(
        cubit.state.field!.phantoms.map((person) => person.id),
        containsAll([id, boris, clara]),
        reason: 'The people seeded through the API must reach the Field',
      );
      expect(cubit.state.selectedPhantomId, isNull);
      const identifierAttribute = 'flt-semantics-identifier';
      final selector = '[$identifierAttribute="constellation.mapNode:fh:$id"]';
      final elements = web.document.querySelectorAll(selector);
      expect(
        elements.length,
        1,
        reason: 'The browser can locate $name on the map',
      );
      final element = elements.item(0)! as web.HTMLElement;
      final bounds = element.getBoundingClientRect();
      final hit = web.document.elementFromPoint(
        bounds.x + bounds.width / 2,
        bounds.y + bounds.height / 2,
      );
      final hitNode = hit?.closest('[$identifierAttribute]');
      expect(
        hitNode?.getAttribute(identifierAttribute),
        'constellation.mapNode:fh:$id',
        reason: 'Chrome hit ${hit?.tagName} at the centre of $name’s element',
      );
      // Send a DOM click through the element Chrome actually hit-tests.
      (hit! as web.HTMLElement).click();
      await pumpBounded(tester);

      expect(cubit.state.selectedPhantomId, id);
      expect(
        find.descendant(
          of: find.byType(PhantomContextPanel),
          matching: find.text(name),
        ),
        findsOneWidget,
      );
    },
  );
}
