import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

void main() {
  testWidgets(
    'a summary half cut by the top of the page is not painted at all',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: TenturaResponsiveScope(
              child: CustomScrollView(
                controller: controller,
                slivers: [
                  TenturaPageTitle.sliver(title: 'Posts', subtitle: 'Summary'),
                  const SliverToBoxAdapter(child: SizedBox(height: 2000)),
                ],
              ),
            ),
          ),
        ),
      );
      final summary = find.text('Summary');
      final rect = tester.getRect(summary);
      double shown() {
        final layer = tester
            .renderObject(
              find
                  .ancestor(
                    of: summary,
                    matching: find.byWidgetPredicate(
                      (w) => w.runtimeType.toString() == '_FadeAtViewportTop',
                    ),
                  )
                  .first,
            )
            .debugLayer;
        return layer == null ? 0 : (layer as OpacityLayer).alpha! / 255;
      }

      Future<double> shownWithCut(double share) async {
        controller.jumpTo(rect.top + rect.height * share);
        await tester.pump();
        return shown();
      }

      expect(shown(), 1);
      expect(await shownWithCut(0), 1);
      expect(await shownWithCut(.25), closeTo(.5, .01));
      expect(await shownWithCut(.5), 0);
      expect(await shownWithCut(.85), 0);
      expect(await shownWithCut(0), 1, reason: 'it comes back on the way up');
    },
  );
}
