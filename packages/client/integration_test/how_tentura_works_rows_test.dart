import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/sheet/how_tentura_works_sheet.dart';
import 'package:tentura/features/home/ui/widget/how_tentura_works_content.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../test/support/orientation_rows.dart';

Iterable<SemanticsNode> _semanticsIn(Element root) {
  final nodes = <int, SemanticsNode>{};

  void visit(Element element) {
    final node = element.renderObject?.debugSemantics;
    if (node != null && !node.isMergedIntoParent) nodes[node.id] = node;
    element.visitChildren(visit);
  }

  visit(root);
  return nodes.values;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'the orientation sheet exposes five named browser buttons',
    (
      tester,
    ) async {
      final l10n = lookupL10n(const Locale('en'));

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showHowTenturaWorksSheet(
                  context,
                  onOpenTab: (_) {},
                ),
                child: Text(l10n.orientationReopen),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text(l10n.orientationReopen));
      await tester.pumpAndSettle();

      final sheet = find.byType(HowTenturaWorksContent);
      expect(sheet, findsOneWidget);
      expect(
        tester.widgetList<TenturaMenuTile>(orientationRows).map((w) => w.title),
        orientationDestinations.map((d) => d.$1),
      );
      for (final (label, _, _) in orientationDestinations) {
        final description = tester
            .widget<TenturaMenuTile>(orientationRow(label))
            .subtitle!;
        final name = l10n.orientationWhereSemantics(label, description);
        final descriptionText = find.descendant(
          of: sheet,
          matching: find.text(description),
        );
        await tester.ensureVisible(descriptionText);
        await tester.pumpAndSettle();

        final named = _semanticsIn(
          sheet.evaluate().single,
        ).where((node) => node.label == name);
        expect(named, hasLength(1), reason: name);

        final browserNode = web.document.getElementById(
          'flt-semantic-node-${named.single.id}',
        );
        expect(browserNode, isNotNull, reason: name);
        final button = browserNode!;
        expect(button.localName, 'flt-semantics', reason: name);
        expect(button.getAttribute('role'), 'button', reason: name);
        expect(button.closest('[aria-hidden="true"]'), isNull, reason: name);
        expect(button.querySelector('flt-semantics'), isNull, reason: name);

        // A leaf button can take its accessible name from its own content.
        // Check the linked semantics element and its role before reading it.
        expect(
          button.getAttribute('aria-label') ?? button.textContent,
          name,
        );
      }
    },
  );
}
