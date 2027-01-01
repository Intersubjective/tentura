import 'dart:async';

import 'package:get_it/get_it.dart';
import 'package:tentura/domain/port/clock_port.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/dashboard_read_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/domain/use_case/field_dashboard_case.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/fake_clock_port.dart';
import '../../../support/field_search_wire.dart';
import '../../../support/statement_app_harness.dart';

final dashboardMonday = DateTime(2028, 9, 11);

/// Install before the signed-in app initializes its dependency graph.
void useDashboardMondayClock() =>
    GetIt.I.registerSingleton<ClockPort>(FakeClockPort(dashboardMonday));

Map<String, Object?> dashboardRangeWire(
  String id,
  String title,
  DateTime start,
  DateTime end, {
  int status = 0,
}) => {
  ...fieldRequest(
    id,
    title,
    status: status,
    endAt: end.toUtc().toIso8601String(),
  ),
  'startAt': start.toUtc().toIso8601String(),
};

ConstellationRequest dashboardRequest(
  String id, {
  DateTime? start,
  int status = 0,
}) => ConstellationRequest(
  id: id,
  title: 'Собрать яблоки $id',
  authorId: 'author',
  status: status,
  addressLabel: 'Сад «Росток»',
  startAt: start,
);

ConstellationField dashboardField({
  List<ConstellationRequest>? requests,
  bool capped = false,
}) => ConstellationField(
  loadedAt: dashboardMonday,
  context: '',
  requestsCapped: capped,
  peers: const [ConstellationPerson(id: 'author', displayName: 'Маша')],
  requests:
      requests ??
      [
        for (var i = 0; i < 8; i++)
          dashboardRequest('$i', start: DateTime(2028, 9, 11 + i, 10)),
        dashboardRequest('undated'),
      ],
);

class DashboardMemoryStore implements DashboardReadPort {
  final accounts = <String, Set<String>>{};
  bool fail = false;
  @override
  Future<Set<String>> read(String viewerId) async => {...?accounts[viewerId]};
  @override
  Future<void> update(
    String viewerId,
    Set<String> ids, {
    required bool read,
  }) async {
    if (fail) throw StateError('not saved');
    final marks = accounts.putIfAbsent(viewerId, () => {});
    if (read) {
      marks.addAll(ids);
    } else {
      marks.removeAll(ids);
    }
  }
}

FieldDashboardCubit dashboardCubit({
  ConstellationField? field,
  DashboardReadPort? store,
  ConstellationFieldHideCase? hideCase,
  String viewerId = 'viewer',
  DateTime Function()? now,
}) => FieldDashboardCubit(
  hideCase: hideCase,
  dashboardCase: FieldDashboardCase(store ?? DashboardMemoryStore()),
  viewerId: viewerId,
  initial: field ?? dashboardField(),
  now: now ?? () => dashboardMonday,
);

Map<String, dynamic> dashboardWire({
  bool capped = true,
  String viewerId = 'viewer',
  String authorId = 'a',
}) {
  final now = dashboardMonday.toUtc();
  final response = constellationFieldWire(
    now: now,
    viewerId: viewerId,
    contacts: {authorId: 'Ann'},
    phantoms: const [],
  );
  final field = response['constellationField'] as Map<String, dynamic>;
  field['requestsCapped'] = capped;
  field['requests'] = [
    {
      '__typename': 'v2_ConstellationRequest',
      'id': 'req-a',
      'authorId': authorId,
      'title': 'Need tools',
      'status': 0,
      'startAt': now.toIso8601String(),
      'addressLabel': 'Orchard',
      'needs': <String>[],
      'lastActivityAt': now.toIso8601String(),
      'hasCoordinates': false,
      'isMine': false,
      'viewerHasActiveHelpOffer': false,
      'viewerIsRoomParticipant': true,
      'viewerHasForwardEdge': false,
      'helpOfferCount': 0,
      'coverSource': 0,
      'has_unread': false,
    },
  ];
  return response;
}

/// Simulate the personal invalidation from another session while the current
/// route is still mounted, keeping the older snapshot and events on the wire.
Future<void> replaceDashboardHides(StatementApp app, Set<String> ids) async {
  app.peer.surroundings['fieldHiddenItems'] = [
    for (final id in ids)
      {
        'targetKind': 0,
        'targetId': id,
        'title': id,
        'authorId': 'event-author',
        'hiddenAt': '2026-12-19T13:00:00Z',
      },
  ];
  final hides = GetIt.I<ConstellationFieldHideCase>();
  unawaited(hides.refresh());
  await app.until(
    'the complete personal exclusions have changed',
    () =>
        hides.requestIds.length == ids.length &&
        hides.requestIds.containsAll(ids),
  );
  await app.settle();
}
