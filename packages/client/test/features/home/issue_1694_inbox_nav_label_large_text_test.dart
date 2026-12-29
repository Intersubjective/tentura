import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/features/home/ui/bloc/home_attention_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_nav_destinations.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../my_work/my_work_test_support.dart';
import '../../support/phone_surface.dart';

class _Accounts implements AttentionAccountPort {
  @override
  Stream<String> get currentAccountChanges => const Stream.empty();
}

Future<void> _pump(
  WidgetTester tester, {
  required Locale locale,
  required double textScale,
  Size size = kPhoneSurface,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  final attention = HomeAttentionCubit(
    buildStubAttentionCase(),
    _Accounts(),
    Logger('issue-1694-nav'),
  );
  addTearDown(attention.close);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: BlocProvider.value(
        value: attention,
        child: Builder(
          builder: (context) {
            final l10n = L10n.of(context)!;
            return Scaffold(
              bottomNavigationBar: HomeBottomNavigationBar(
                selectedIndex: 2,
                onDestinationSelected: (_) {},
                destinations: [
                  for (final item in homeNavDestinations(l10n, badged: false))
                    HomeNavDestination(
                      icon: item.icon,
                      selectedIcon: item.selectedIcon,
                      label: item.label,
                    ),
                ],
              ),
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('issue 1694: RU Activity nav label at 375×667 text scale 2.0', (
    tester,
  ) async {
    final l10n = lookupL10n(const Locale('ru'));
    await _pump(tester, locale: const Locale('ru'), textScale: 2);
    expect(find.text(l10n.inbox), findsOneWidget);
    expect(find.textContaining('Активно…'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('issue 1694: RU Activity nav label at 320×568 text scale 1.0', (
    tester,
  ) async {
    final l10n = lookupL10n(const Locale('ru'));
    await _pump(
      tester,
      locale: const Locale('ru'),
      textScale: 1,
      size: kNarrowPhoneSurface,
    );
    expect(find.text(l10n.inbox), findsOneWidget);
    expect(find.textContaining('Активно…'), findsNothing);
  });
}
