import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/results/dashboard_results.dart';

import '../../../../support/field_journey.dart';
import '../../../../support/field_search_wire.dart';
import '../../../../support/statement_app_harness.dart';

const closedAt = '2026-12-19T23:30:00Z';
const phone = Size(375, 667);
const desktop = Size(1440, 900);
final results = find.byType(DashboardResults);
FieldDashboardCubit dashboard(FieldJourney field) =>
    field.tester.widget<DashboardResults>(results.last).actions.cubit;

Map<String, Object?> person(int n) => {
  '__typename': 'v2_BeaconHierarchyOwnerSummary',
  'id': 'person$n',
  'displayName': 'Мария$n',
  'avatarImageId': null,
};

class ResultsWire {
  ResultsWire(this.count, {this.total = 2, this.fail = false});
  int count;
  int total;
  bool fail;
  int calls = 0;
  final longTitle = 'Длинное название запроса ' * 6;
  Map<String, Object?> row(int i) => {
    '__typename': 'v2_DashboardResult',
    'beaconId': 'done$i',
    'title': i == 0 ? longTitle : 'Заголовок$i',
    'authorId': 'author$i',
    'authorName': 'Автор$i',
    'authorImage': null,
    'closedAt': closedAt,
    'helpers': {
      '__typename': 'v2_DashboardResultHelpers',
      'total': total,
      'people': List.generate(total.clamp(0, 3), person),
      'continuation': total > 3 ? 'more$i' : null,
    },
  };
  Map<String, Object?> page(PeerRequest request) {
    calls++;
    if (fail) throw const PeerRejection(1001);
    expect(request.variables['limit'], 2);
    return {
      '__typename': 'v2_DashboardResultsPage',
      'results': List.generate(count.clamp(0, 2), row),
      'continuation': count > 2 ? 'next' : null,
    };
  }

  void install(StatementApp app) {
    app.peer.surroundings['dashboardResults'] = page;
  }

  void withEvents(StatementApp app) {
    install(app);
    app.peer.surroundings['constellationFieldEvents'] = (String _) => {
      '__typename': 'v2_ConstellationFieldEvents',
      'capped': false,
      'events': [
        for (final type in ['closure', 'enoughHelp'])
          {
            '__typename': 'v2_ConstellationFieldEvent',
            'key': '$type:done0:1',
            'type': type,
            'beaconId': 'done0',
            'title': 'Event',
            'authorId': 'author0',
            'authorName': 'Анна',
            'authorImage': null,
            'occurredAt': closedAt,
          },
      ],
    };
  }
}

void noOpen(FieldSearchServer server) {
  server.parts = {'requestsCapped': false, 'requests': <Object?>[]};
}

Future<void> press(FieldJourney field, Finder target) async {
  await field.tester.ensureVisible(target);
  await field.app.settle(rounds: 2);
  await field.tester.tap(target);
  await field.app.settle(rounds: 8);
}
