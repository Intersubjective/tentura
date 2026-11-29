import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';

import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a placeholder-only tag shows and focuses its member on a Russian phone',
    (
      tester,
    ) async {
      final email = '${uniqueRunId('placeholder-tag')}@test.tentura.local';
      await launchRussianPhone(tester, email);
      const name = 'Анна Соседка';
      const other = 'Борис Сосед';
      const tag = 'Соседи';
      final tagged = await createPhonePlaceholder(email: email, name: name);
      final untagged = await createPhonePlaceholder(
        email: email,
        name: other,
        x: -1.25,
      );
      await createPersonTagWithMembers(name: tag, personIds: [tagged]);
      await openRussianPhoneField(tester);
      await GetIt.I<PeopleTagsCase>().load();
      await reloadConstellation(tester);

      final badges = find.byKey(phantomBadgeKey);
      await pumpUntilVisible(tester, phantomMarker(untagged));
      expect(badges, findsNWidgets(2));
      await tapAndSettle(
        tester,
        find.descendant(
          of: find.byType(ConstellationTagRow),
          matching: find.text(tag),
        ),
      );
      await tapAndSettle(tester, find.text('Открыть вид тега'));

      expect(find.text('$tag · 1'), findsOneWidget);
      expect(badges, findsOneWidget);
      expect(phantomMarker(tagged), findsOneWidget);
      expect(phantomMarker(untagged), findsNothing);
      await tapAndSettle(
        tester,
        find.byKey(
          const Key('constellation-tag-view-overflow'),
        ),
      );
      await tapAndSettle(tester, find.text('Найти в теге'));
      final results = find.byKey(
        const Key('constellation-tag-view-find-results'),
      );
      final result = find.descendant(of: results, matching: find.text(name));
      expect(result, findsOneWidget);
      expect(
        find.descendant(of: results, matching: find.text(other)),
        findsNothing,
      );

      final cubit = readConstellationCubit(tester);
      final graph = cubit.graphController;
      final point =
          graph.getPositionOrNullForId('fh:$tagged') ??
          (throw StateError('Tagged placeholder was not laid out'));
      final size =
          graph.viewportSize ?? (throw StateError('Map has no viewport'));
      final centre = size.center(Offset.zero);
      graph.jumpToPosition(point + const Offset(800, 800));
      await pumpBounded(tester);
      double distance() =>
          (graph.sceneToViewportLocal(point) - centre).distance;
      expect(distance(), greaterThan(100));
      await tapAndSettle(tester, result);
      expect(cubit.state.selectedPhantomId, tagged);
      expect(distance(), lessThan(100));
      expect(phantomMarker(tagged).hitTestable(), findsOneWidget);
    },
  );
}
