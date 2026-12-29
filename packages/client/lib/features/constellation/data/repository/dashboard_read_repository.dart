import 'dart:convert';
import 'package:injectable/injectable.dart';
import 'package:tentura/data/database/database.dart';
import '../../domain/port/dashboard_read_port.dart';

/// Only IDs go to Drift. A transaction merges changes from successive sessions.
@LazySingleton(as: DashboardReadPort)
final class DashboardReadRepository implements DashboardReadPort {
  DashboardReadRepository(this._db);
  final Database _db;
  String _key(String viewerId) => 'constellation:dashboard:read:v1:$viewerId';

  @override
  Future<Set<String>> read(String viewerId) async {
    final row = await _db.managers.settings
        .filter((f) => f.key.equals(_key(viewerId)))
        .getSingleOrNull();
    final data = row?.valueText;
    if (data == null) return {};
    return (jsonDecode(data) as List).whereType<String>().toSet();
  }

  @override
  Future<void> update(String viewerId, Set<String> ids, {required bool read}) =>
      _db.transaction(() async {
        final marks = await this.read(viewerId);
        if (read) {
          marks.addAll(ids);
        } else {
          marks.removeAll(ids);
        }
        await _db.managers.settings.create(
          (o) => o(
            key: _key(viewerId),
            valueText: Value(jsonEncode(marks.toList())),
          ),
          mode: InsertMode.insertOrReplace,
        );
      });
}
