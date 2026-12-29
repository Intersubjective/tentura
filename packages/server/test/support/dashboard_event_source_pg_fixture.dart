// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:test/test.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/gql_public/image_public_record.dart';
import 'package:tentura_server/domain/port/dashboard_read_storage_port.dart';
import 'package:tentura_server/domain/request_context.dart';

import 'field_events_pg_fixture.dart';

typedef DashboardRow = ConstellationFieldEvent<ImagePublicRecord>;

Future<T> _asViewer<T>(String viewer, Future<T> Function() action) async {
  final context = RequestContext(requestId: 'dashboard-events')..actor = viewer;
  try {
    return await context.run(action);
  } finally {
    context.dispose();
  }
}

typedef _DashboardRead = Future<Iterable<DashboardRow>> Function();

/// The port does not yet have a declared read. As in presence_batch.dart,
/// select a typed tear-off by its contract, not by guessing a member name.
/// The legacy Field page (events plus capped) cannot match the unread list.
_DashboardRead _dashboardRead(String viewer) {
  final results = {
    vm.reflectType(Future<List<DashboardRow>>),
    vm.reflectType(Future<Iterable<DashboardRow>>),
  };
  for (final library in vm.currentMirrorSystem().libraries.values) {
    final uri = library.uri.toString();
    if (!uri.startsWith('package:tentura_server/domain/port/') &&
        !uri.startsWith('package:tentura_server/data/repository/')) {
      continue;
    }
    for (final port
        in library.declarations.values.whereType<vm.ClassMirror>()) {
      if (port.isPrivate ||
          port.typeVariables.isNotEmpty ||
          !getIt.isRegistered<Object>(type: port.reflectedType)) {
        continue;
      }
      // instanceMembers omits abstract interface methods on the server VM.
      for (final method
          in port.declarations.values.whereType<vm.MethodMirror>()) {
        if (method.isStatic ||
            method.isPrivate ||
            !method.isRegularMethod ||
            !results.contains(method.returnType)) {
          continue;
        }
        final source = getIt.get<Object>(type: port.reflectedType);
        final Object? read = vm
            .reflect(source)
            .getField(method.simpleName)
            .reflectee;
        if (read is _DashboardRead) return read;
        if (read
            is Future<Iterable<DashboardRow>> Function({
              required String viewerId,
            })) {
          return () => read(viewerId: viewer);
        }
        if (read is Future<Iterable<DashboardRow>> Function(String)) {
          return () => read(viewer);
        }
      }
    }
  }
  fail(
    'No registered server port returns unread Dashboard events for the authenticated viewer.',
  );
}

Future<List<DashboardRow>> readDashboard([String viewer = fieldViewer]) =>
    _asViewer(viewer, () async {
      final read = _dashboardRead(viewer);
      return (await read()).toList();
    });

Future<void> markDashboardRead(
  DashboardEventIdentity identity, [
  String viewer = fieldViewer,
]) => _asViewer(
  viewer,
  () => getIt<DashboardReadStoragePort>().markRead(
    identity,
    'read-${identity.key}',
  ),
);

/// The session fixture may already have activated the account. Seed the
/// original login instant independently of the timestamps of lifecycle rows.
Future<DateTime> activateDashboard(
  FieldEventsPgFixture f, {
  String viewer = fieldViewer,
  int daysAgo = 0,
}) async {
  // A non-zero sub-millisecond component exposes accidental truncation.
  final row = await f.db.execute('''
INSERT INTO public.dashboard_activation (viewer_id, activated_at)
VALUES ('$viewer', date_trunc('milliseconds', clock_timestamp())
  + interval '123 microseconds' - interval '$daysAgo days')
ON CONFLICT (viewer_id) DO UPDATE SET activated_at = EXCLUDED.activated_at
RETURNING activated_at
''');
  return (row.single.single! as DateTime).toUtc();
}

String transitionKey(String id, String type, DateTime at) =>
    '$id:$type:${at.microsecondsSinceEpoch}';
