import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/updates/ui/widget/updates_refresh_error_banner.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/notice_expectations.dart';
import '../../../../support/phone_surface.dart';

void main() {
  for (final fullWidth in [false, true]) {
    testWidgets(
      fullWidth
          ? 'feed refresh failure shows an edge-to-edge danger shared notice and retries once per tap'
          : 'inline refresh failure shows a warning notice on a card and retries once',
      (tester) async {
        await usePhoneSurface(tester);
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        var retries = 0;
        void retry() => retries++;
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: fullWidth
                    ? UpdatesRefreshErrorBanner(onRetry: retry)
                    : UpdatesRefreshErrorRow(onRetry: retry),
              ),
            ),
          ),
        );

        final message = find.text(l10n.updatesRefreshFailedBanner);
        final action = find.text(l10n.myWorkRetry);
        expect(message, findsOneWidget);
        expect(action, findsOneWidget);
        expectNoticeMessageSemantics(l10n.updatesRefreshFailedBanner);
        expectNoticeActionSemantics(tester, action);
        for (var tap = 1; tap <= (fullWidth ? 2 : 1); tap++) {
          await tester.tap(action);
          await tester.pump();
          expect(retries, tap);
        }
        final notice = expectWrappedNotice(
          tester,
          message: message,
          wrapper: fullWidth ? null : TenturaTechCard,
          tone: fullWidth ? TenturaTone.danger : TenturaTone.warn,
          icon: fullWidth ? null : Icons.cloud_off_outlined,
        );
        expect(find.descendant(of: notice, matching: action), findsOneWidget);
        if (fullWidth) expectNoticeBar(tester, notice);
      },
    );
  }
}
