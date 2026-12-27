import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

void main() {
  testWidgets('a lost connection is said once: the panel takes down the bar '
      'and keeps the next one away', (tester) async {
    const error = ConnectionUplinkException();
    final l10n = lookupL10n(const Locale('ru'));
    final panel = ValueNotifier(false);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: panel,
            builder: (c, shown, _) {
              context = c;
              return shown
                  ? ScreenLoadErrorPanel(
                      details: describeScreenLoadError(
                        error: error,
                        l10n: l10n,
                      ),
                      onRetry: () {},
                    )
                  : const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(NetworkErrorPresence.covers(error), isFalse);
    NetworkErrorPresence.track(
      context,
      error,
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('bar')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('bar'), findsOneWidget);

    panel.value = true;
    await tester.pumpAndSettle();

    expect(find.text('bar'), findsNothing);
    expect(NetworkErrorPresence.covers(error), isTrue);
    expect(NetworkErrorPresence.covers(StateError('other')), isFalse);
    expect(find.text(l10n.screenLoadErrorNetworkBody), findsOneWidget);
  });

  testWidgets('a panel leaves alone a bar whose screen is gone', (
    tester,
  ) async {
    const error = ConnectionUplinkException();
    final l10n = lookupL10n(const Locale('en'));
    Future<void> show(Key key, Widget body) => tester.pumpWidget(
      MaterialApp(
        key: key,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Scaffold(body: body),
      ),
    );
    await show(const Key('before'), const SizedBox.shrink());
    final context = tester.element(find.byType(Scaffold));
    NetworkErrorPresence.track(
      context,
      error,
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('bar')),
      ),
    );
    await tester.pump();

    await show(
      const Key('after'),
      ScreenLoadErrorPanel(
        details: describeScreenLoadError(error: error, l10n: l10n),
        onRetry: () {},
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text(l10n.screenLoadErrorNetworkBody), findsOneWidget);
  });
}
