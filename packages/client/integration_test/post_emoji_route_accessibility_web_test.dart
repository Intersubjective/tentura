import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import '../test/features/post_view/post_view_route_test.dart'
    show exercisePostEmojiRouteTransition;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;

  testWidgets('Chrome exposes the Emoji button as a Post opens and closes', (
    tester,
  ) async {
    // Match the native repro and sample early animation frames even on a
    // busy Chrome runner, where pump advances using a real clock.
    final semantics = tester.ensureSemantics();
    final previousTimeDilation = timeDilation;
    timeDilation = 3;
    try {
      await exercisePostEmojiRouteTransition(
        tester,
        checkBrowserSemantics: (count, stage) {
          const id = TestIds.roomEmojiButton;
          final buttons = web.document.querySelectorAll(
            'flt-semantics[flt-semantics-identifier="$id"]',
          );
          expect(buttons.length, count, reason: stage);
          if (count == 1) {
            final button = buttons.item(0)! as web.Element;
            expect(button.getAttribute('role'), 'button', reason: stage);
            expect(
              button.closest('[aria-hidden="true"]'),
              isNull,
              reason: stage,
            );
          }
        },
      );
    } finally {
      semantics.dispose();
      timeDilation = previousTimeDilation;
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
