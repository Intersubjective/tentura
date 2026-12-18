import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/util/constellation_graph_scene.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Hide from Field removes a person I pinned and then blocked', (
    tester,
  ) async {
    await launchApp(app.main);
    final fixture = await bootstrapFixture(runId: uniqueRunId('hide-blocked'));
    await loginAs(tester, fixture.authorEmail);
    await GetIt.I<SettingsCubit>().setLocalePreference('ru');
    final personId = fixture.helperUserId;
    await userSubscribe(personId);
    await upsertConstellationAnchor(
      targetKind: 'PERSON',
      targetId: personId,
      xUnits: 3,
      yUnits: 2,
    );
    await GetIt.I<BlockCase>().block(objectId: personId, cascadeMode: 0);
    final projection = await fetchConstellationAnchorProjection();
    expect(
      projection['pinnedPeers'],
      contains(
        allOf(
          containsPair('id', personId),
          containsPair('pinState', 'blockedByMe'),
        ),
      ),
    );

    await openConstellation(tester);
    await setConstellationViewMode(tester, ConstellationViewMode.map);
    await tapConstellationControl(
      tester,
      find.byKey(TestIds.key(TestIds.constellationFitAll)),
    );
    final target = ConstellationAnchorTarget.person(personId);
    final nodeId = constellationGraphNodeIdForTarget(target);
    await tapConstellationMapNodeInScene(tester, target);
    final panel = find.byType(GraphPersonContextPanel);
    await pumpUntilVisible(tester, panel);
    final l10n = L10n.of(tester.element(panel))!;
    expect(l10n.localeName, 'ru');
    Finder panelLabel(String label) =>
        find.descendant(of: panel, matching: find.text(label));
    expect(panelLabel(l10n.unblockUserMenuItem), findsOneWidget);
    expect(panelLabel(l10n.constellationUnpinTarget), findsOneWidget);

    final probe = BrowserGraphqlTransportProbe()..install();
    addTearDown(probe.dispose);
    await tapConstellationControl(
      tester,
      panelLabel(l10n.constellationHideFromField),
    );
    Iterable<Map<String, dynamic>> hideWrites() =>
        probe.entries.where((entry) => entry['operation'] == 'FieldHide');
    await pumpUntil(
      tester,
      () => hideWrites().any((entry) => entry['completed'] == true),
      label: 'the server replies to the Field hide mutation',
    );
    final mutation = hideWrites().single;
    expect(mutation['variables'], {
      'targetKind': ConstellationFieldTargetKind.person.wireValue,
      'targetId': personId,
    });
    final success = find.text(l10n.constellationHiddenFromFieldSnack);
    final error = find.text(l10n.errorGenericAction);
    await pumpUntil(
      tester,
      () => finderHasMatch(success) || finderHasMatch(error),
      label: 'the result of hiding the blocked pin is shown',
    );
    expect(
      mutation['response'],
      allOf(
        containsPair('data', containsPair('fieldHide', isTrue)),
        isNot(contains('errors')),
      ),
    );
    final graph = readConstellationCubit(tester).graphController;
    expect(
      {
        'success shown': finderHasMatch(success),
        'error shown': finderHasMatch(error),
        'person still on the Field':
            graph.renderSnapshot.resolvePosition(nodeId) != null,
      },
      {
        'success shown': true,
        'error shown': false,
        'person still on the Field': false,
      },
    );
    expect(tester.takeException(), isNull);
  });
}
