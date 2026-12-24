import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/port/beacon_write_port.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import 'support/e2e_test_helpers.dart';
import 'support/reveal_forward_recipient.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Forward picker announces capability and lineage hints', (
    tester,
  ) async {
    await launchApp(app.main);
    final fixture = await bootstrapFixture(runId: uniqueRunId('forward-chips'));
    await logout(tester);
    await loginAs(tester, fixture.authorEmail);
    await GetIt.I<SettingsCubit>().setLocalePreference('ru');

    const needed = CapabilityTag.tools;
    const other = CapabilityTag.transport;
    await GetIt.I<CapabilityRepositoryPort>().setPrivateLabels(
      subjectId: fixture.helperUserId,
      slugs: [needed.slug, other.slug],
    );
    final requestId = await createPublishedBeacon(
      title: uniqueRequestTitle('Capability hints'),
      needSlug: needed.slug,
    );
    await goToDeepLink(tester, '$kPathForwardBeacon/$requestId');
    final checkbox = await revealForwardRecipientCheckbox(
      tester,
      fixture.helperUserId,
    );
    final context = tester.element(checkbox);
    // The runner sets Chrome's outer window to 375×806. MediaQuery measures
    // the app viewport inside that window.
    expect(MediaQuery.sizeOf(context), const Size(375, 667));
    expect(Localizations.localeOf(context).languageCode, 'ru');

    final l10n = lookupL10n(const Locale('ru'));
    final rowId = TestIds.forwardRecipient(fixture.helperUserId);
    final row = find.byKey(TestIds.key(rowId));
    final rowSemantics = find.semantics.byPredicate(
      (node) => node.identifier == rowId,
    );
    final matched = needed.labelOf(l10n);
    final plain = other.labelOf(l10n);
    final matchDescription = l10n.forwardRecipientCapabilityMatchesNeed;
    Finder inRow(Finder matching) =>
        find.descendant(of: row, matching: matching);

    void expectSpokenLabelInRow(Pattern label) {
      expect(rowSemantics, findsOne);
      expect(
        find.semantics.descendant(
          of: rowSemantics,
          matching: find.semantics.byLabel(label),
          matchRoot: true,
        ),
        findsOne,
      );
    }

    expect(inRow(find.text('★ $matched')), findsOneWidget);
    expect(inRow(find.byTooltip(matchDescription)), findsOneWidget);
    expect(inRow(find.text(plain)), findsOneWidget);
    await tester.ensureVisible(inRow(find.text(plain)));
    await tester.pump();
    expectSpokenLabelInRow('$matchDescription: $matched');
    expectSpokenLabelInRow(plain);

    await forwardBeaconTo(
      beaconId: requestId,
      recipientId: fixture.helperUserId,
    );
    final requests = GetIt.I<BeaconWritePort>();
    final derived = await requests.fork(requestId);
    await requests.publishDraft(derived.id);
    await goToDeepLink(tester, '$kPathForwardBeacon/${derived.id}');
    final badgeLabel = l10n.beaconLineageForwardBadge;
    final badge = inRow(find.text(badgeLabel));
    await pumpUntilVisible(tester, badge);
    await tester.ensureVisible(badge);
    await tester.pump();
    expect(badge, findsOneWidget);
    expectSpokenLabelInRow(RegExp(RegExp.escape(badgeLabel)));
    expect(tester.takeException(), isNull);
  });
}
