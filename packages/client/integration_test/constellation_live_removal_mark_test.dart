import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/data/service/remote_api_client/realtime_transport_status.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/phantoms/data/gql/_g/phantom_request_removal.req.gql.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the open Field shows a removal mark when another person asks', (
    tester,
  ) async {
    await launchApp(app.main);
    final users = await bootstrapFixture(runId: uniqueRunId('field-removal'));
    await loginAs(tester, users.authorEmail);
    await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceRu);
    await pumpBounded(tester);
    const name = 'Анна Соседка';
    final id = await createPhonePlaceholder(
      email: users.authorEmail,
      name: name,
    );

    await openConstellation(tester);
    await setConstellationViewMode(tester, ConstellationViewMode.map);
    final hint = find.byKey(const Key('constellation.field_hold_hint'));
    if (finderHasMatch(hint)) {
      await tapAndSettle(
        tester,
        find.descendant(of: hint, matching: find.text('Ок')),
      );
    }
    final field = readConstellationCubit(tester);
    final graph = field.graphController;
    await pumpUntil(
      tester,
      () => graph.getPositionOrNullForId('fh:$id') != null,
      label: 'the owner’s entry is on the Field',
    );
    graph.jumpToPosition(graph.getPositionOrNullForId('fh:$id')!);
    await pumpBounded(tester);
    await tapAndSettle(tester, phantomMarker(id).hitTestable());
    final panel = find.byType(PhantomContextPanel);
    await pumpUntilVisible(tester, panel);

    final removalMark = find.descendant(
      of: panel,
      matching: find.textContaining(
        'попросил(а) удалить «$name» с вашей карты',
      ),
    );
    expect(
      find.descendant(of: panel, matching: find.text(name)),
      findsOneWidget,
    );
    expect(removalMark, findsNothing);
    expect(
      field.state.field!.phantoms
          .singleWhere((p) => p.id == id)
          .removalRequests,
      isEmpty,
    );

    await GetIt.I<RemoteApiService>().realtimeTransportStatus
        .firstWhere(
          (status) =>
              status.accountId == users.authorUserId &&
              status.phase == RealtimeTransportPhase.authenticated,
        )
        .timeout(const Duration(seconds: 10));

    final reply = await postGraphQlAsUser(
      email: users.helperEmail,
      restoreEmail: users.authorEmail,
      request: GPhantomRequestRemovalReq((b) => b.vars.id = id),
    );
    expect(reply['data'], containsPair('phantomRequestRemoval', true));

    await pumpUntilVisible(
      tester,
      removalMark,
      label: 'the removal mark on the owner’s still-open entry',
      timeout: const Duration(seconds: 10),
    );
    expect(readConstellationCubit(tester), same(field));
    final entry = field.state.field!.phantoms.singleWhere((p) => p.id == id);
    expect(entry.removalRequests.single.askerId, users.helperUserId);
    expect(removalMark, findsOneWidget);
  });
}
