import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import '../test/support/post_forward_semantics_expectations.dart';
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a screen reader can name and toggle Post forwarding on a phone',
    (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        await launchApp(app.main);
        await pumpSettleBounded(tester);
        final fixture = await bootstrapFixture(
          runId: uniqueRunId('post-switch'),
        );
        await loginAs(tester, fixture.authorEmail);
        await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceRu);
        await pumpBounded(tester);
        await goToPath(tester, kPathPostNew);
        final screen = find.byType(PostCreateScreen);
        await pumpUntilVisible(tester, screen);
        final name = lookupL10n(const Locale('ru')).postCreateAllowForwarding;
        final visibleLabel = find.text(name);
        if (visibleLabel.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            visibleLabel,
            150,
            scrollable: find
                .descendant(of: screen, matching: find.byType(Scrollable))
                .first,
            maxScrolls: 12,
          );
        }
        await tester.ensureVisible(visibleLabel);
        await pumpBounded(tester);
        expect(visibleLabel, findsOneWidget);

        final node = expectSinglePostForwardControl(
          tester,
          name: name,
          enabled: true,
        );
        final domId = 'flt-semantic-node-${node.id}';
        expect(
          web.document.getElementById(domId)?.getAttribute('role'),
          'switch',
        );
        expect(
          web.document.getElementById(domId)?.getAttribute('aria-checked'),
          'true',
        );
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        tester.binding.platformDispatcher.onSemanticsActionEvent!(
          SemanticsActionEvent(
            type: SemanticsAction.tap,
            viewId: tester.view.viewId,
            nodeId: node.id,
          ),
        );
        await pumpBounded(tester);
        final changed = expectSinglePostForwardControl(
          tester,
          name: name,
          enabled: false,
        );
        expect(
          web.document
              .getElementById('flt-semantic-node-${changed.id}')
              ?.getAttribute('aria-checked'),
          'false',
        );
      } finally {
        semantics.dispose();
      }
    },
  );
}
