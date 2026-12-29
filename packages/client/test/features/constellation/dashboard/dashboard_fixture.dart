import '../../../support/constellation_field_wire_fixture.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/dashboard_read_port.dart';
import 'package:tentura/features/constellation/domain/use_case/field_dashboard_case.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';

final dashboardMonday = DateTime(2028, 9, 11);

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
  String viewerId = 'viewer',
  DateTime Function()? now,
}) => FieldDashboardCubit(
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
