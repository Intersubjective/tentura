import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/data/database/database.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/settings/data/repository/settings_repository.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';

SettingsRepositoryPort Function() newPushChoiceStorage() {
  final db = Database(
    const Env(),
    Logger('push-choice'),
    NativeDatabase.memory(),
  );
  addTearDown(db.close);
  return () => SettingsRepository(db);
}
