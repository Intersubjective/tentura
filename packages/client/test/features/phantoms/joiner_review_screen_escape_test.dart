import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/phantoms/domain/entity/joiner_review.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/screen/joiner_review_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

class _NoopPhantomRepository implements PhantomRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  testWidgets('Escape closes the joiner review screen (#1573)', (tester) async {
    final review = JoinerReview(
      owners: [(id: 'U1', title: 'Ada')],
      pendingProposals: [(id: 'P1', ownerTitle: 'Ada')],
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: TenturaResponsiveScope(
          child: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () {
                    Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        fullscreenDialog: true,
                        builder: (_) => JoinerReviewScreen(
                          review: review,
                          repository: _NoopPhantomRepository(),
                          onPendingChanged: (_) {},
                        ),
                      ),
                    );
                  },
                  child: const Text('Open review'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
    expect(find.byType(JoinerReviewScreen), findsOneWidget);

    // An empty corner: a click beside the controls keeps the shortcut working.
    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    expect(find.byType(JoinerReviewScreen), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(JoinerReviewScreen), findsNothing);
  });
}
