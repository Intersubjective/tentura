import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/data/database/database.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/dashboard_read_repository.dart';

void main() {
  test(
    'independent readers share per-account marks without replacing unrelated IDs',
    () async {
      final db = Database(const Env(), Logger('test'), NativeDatabase.memory());
      addTearDown(db.close);
      final a = DashboardReadRepository(db);
      final b = DashboardReadRepository(db);
      await Future.wait([
        a.update('a', {'x', 'y'}, read: true),
        b.update('a', {'z'}, read: true),
      ]);
      await b.update('b', {'x'}, read: true);
      await a.update('a', {'x'}, read: false);
      expect(await b.read('a'), {'y', 'z'});
      expect(await a.read('b'), {'x'});
    },
  );
}
