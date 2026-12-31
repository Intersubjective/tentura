import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/port/attention_repository_port.dart';

import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a dismissed joined card stays gone on a Russian phone', (
    tester,
  ) async {
    const email = String.fromEnvironment('QA_JOINED_PHONE_OWNER');
    expect(email, isNotEmpty, reason: 'The runner must seed the joined cards');
    await launchRussianPhone(tester, email);
    await openRussianPhoneField(tester);

    const first = 'Анна Соседка';
    const second = 'Борис Сосед';
    Finder notice(String name) =>
        find.text('«$name» теперь в Тентуре — связать?');
    final dismissed = notice(first);
    final remaining = notice(second);
    await pumpUntilVisible(tester, dismissed);
    await pumpUntilVisible(tester, remaining);
    expect(dismissed, findsOneWidget);
    expect(remaining, findsOneWidget);

    final card = find.ancestor(
      of: dismissed,
      matching: find.byType(TenturaTechCard),
    );
    expect(card, findsOneWidget);
    final link = find.descendant(
      of: card,
      matching: find.widgetWithText(TextButton, 'Связать'),
    );
    expect(link, findsOneWidget);
    await tapAndSettle(tester, link);
    final picker = find.text('Выберите человека на своём поле');
    await pumpUntilVisible(tester, picker);
    expect(find.byType(ListTile), findsWidgets);
    Navigator.of(tester.element(picker)).pop();
    await pumpSettleBounded(tester);

    final close = find.descendant(
      of: card,
      matching: find.byTooltip('Закрыть'),
    );
    await tapAndSettle(tester, close);
    await pumpUntil(
      tester,
      () => !finderHasMatch(dismissed),
      label: 'the first card is dismissed',
    );
    expect(remaining, findsOneWidget);

    final person = readConstellationCubit(tester).state.field?.phantoms
        .singleWhere((person) => person.displayName == first);
    if (person == null) throw StateError('Dismiss removed the saved person');
    final repository = GetIt.I<AttentionRepositoryPort>();
    await pumpUntilAsync(tester, () async {
      final feed = await repository.fetch(
        view: AttentionView.all,
        surface: AttentionSurface.fieldPersonLinks,
      );
      return feed.page.items.any((receipt) {
        final notice = receipt.personLinkNotice;
        return notice is PersonJoinedNotice &&
            notice.phantomId == person.id &&
            receipt.isSeen;
      });
    }, label: 'dismissal saved by the server');

    await GetIt.I<AttentionCase>().refresh(
      destinationId: AttentionFeedDestinationId.fieldPersonLinks,
    );
    await pumpSettleBounded(tester);
    expect(dismissed, findsNothing);
    expect(remaining, findsOneWidget);

    await goToPath(tester, kPathPeople);
    await openRussianPhoneField(tester);
    await reloadConstellation(tester);
    await pumpUntilVisible(tester, remaining);
    expect(dismissed, findsNothing);
    final phantoms = readConstellationCubit(tester).state.field?.phantoms ?? [];
    expect(
      phantoms.map((person) => person.displayName),
      unorderedEquals([first, second]),
    );
    expect(phantomMarker(person.id), findsOneWidget);
  });
}
