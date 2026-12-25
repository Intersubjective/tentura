import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/data/database/database.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/use_case/notification_offer_case.dart';
import 'package:tentura/features/settings/data/repository/settings_repository.dart';

import '../notification/fcm_case_test.dart' show FakeFcmLocal;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('Notification offer history on this device', () {
    late Directory directory;
    Database? database;
    late DateTime now;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('offer_history_');
      now = DateTime.utc(2027, 3, 1, 12);
    });

    tearDown(() async {
      await database?.close();
      database = null;
      directory.deleteSync(recursive: true);
    });

    /// A fresh app start over the same database file.
    Future<NotificationOfferCase> restart() async {
      await database?.close();
      final opened = database = Database(
        const Env(),
        Logger('test'),
        NativeDatabase(File('${directory.path}/settings.sqlite')),
      );
      return NotificationOfferCase(
        FakeFcmLocal()..status = NotificationPermissionStatus.notDetermined,
        SettingsRepository(opened),
        clock: () => now,
      );
    }

    test('sessions are counted across restarts, per account', () async {
      var offers = await restart();
      expect(await offers.startSession(accountId: 'a'), isFalse);
      offers = await restart();
      expect(await offers.startSession(accountId: 'a'), isFalse);
      expect(await offers.startSession(accountId: 'b'), isFalse);
      offers = await restart();
      expect(await offers.startSession(accountId: 'a'), isTrue);
      expect(await offers.startSession(accountId: 'b'), isFalse);
    });

    test('used moments and the snooze survive a restart and do not reach '
        'another account', () async {
      var offers = await restart();
      expect(
        await offers.claimOffer(
          accountId: 'a',
          trigger: NotificationOfferTrigger.requestShared,
        ),
        isTrue,
      );
      await offers.snooze(accountId: 'a');

      offers = await restart();
      expect(
        await offers.claimOffer(
          accountId: 'a',
          trigger: NotificationOfferTrigger.helpOffered,
        ),
        isFalse,
      );
      expect(
        await offers.claimOffer(
          accountId: 'b',
          trigger: NotificationOfferTrigger.requestShared,
        ),
        isTrue,
      );
      now = now.add(const Duration(days: 7));
      offers = await restart();
      expect(
        await offers.claimOffer(
          accountId: 'a',
          trigger: NotificationOfferTrigger.requestShared,
        ),
        isFalse,
      );
      expect(
        await offers.claimOffer(
          accountId: 'a',
          trigger: NotificationOfferTrigger.helpOffered,
        ),
        isTrue,
      );
    });

    test('the limit of three survives restarts and is per account', () async {
      var offers = await restart();
      expect(await offers.startSession(accountId: 'a'), isFalse);
      expect(await offers.startSession(accountId: 'a'), isFalse);
      expect(await offers.startSession(accountId: 'a'), isTrue);
      for (final trigger in [
        NotificationOfferTrigger.requestShared,
        NotificationOfferTrigger.helpOffered,
      ]) {
        offers = await restart();
        expect(
          await offers.claimOffer(accountId: 'a', trigger: trigger),
          isTrue,
        );
      }
      // Account A has had three offers; its unused moment would be a fourth.
      offers = await restart();
      expect(
        await offers.claimOffer(
          accountId: 'a',
          trigger: NotificationOfferTrigger.invitationAccepted,
        ),
        isFalse,
      );
      offers = await restart();
      expect(
        await offers.claimOffer(
          accountId: 'b',
          trigger: NotificationOfferTrigger.invitationAccepted,
        ),
        isTrue,
      );
    });
  });
}
