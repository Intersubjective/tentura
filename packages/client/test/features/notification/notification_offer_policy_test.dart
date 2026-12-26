import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/data/database/database.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/use_case/notification_offer_case.dart';
import 'package:tentura/features/settings/data/repository/settings_repository.dart';

import 'fcm_case_test.dart' show FakeFcmLocal;

const _account = 'account-a';
const _week = Duration(days: 7);
const _second = Duration(seconds: 1);

/// The actions that can lead to an offer; the third session is driven through
/// startSession.
const _actions = [
  NotificationOfferTrigger.requestShared,
  NotificationOfferTrigger.helpOffered,
  NotificationOfferTrigger.invitationAccepted,
];

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Database database;
  late SettingsRepository settings;
  late FakeFcmLocal local;
  late DateTime now;
  late NotificationOfferCase offers;

  setUp(() {
    database = Database(const Env(), Logger('test'), NativeDatabase.memory());
    settings = SettingsRepository(database);
    local = FakeFcmLocal()..status = NotificationPermissionStatus.notDetermined;
    now = DateTime.utc(2027, 3, 1, 12);
    offers = NotificationOfferCase(local, settings, clock: () => now);
  });

  tearDown(() => database.close());

  Future<bool> act(NotificationOfferTrigger trigger) =>
      offers.claimOffer(accountId: _account, trigger: trigger);
  Future<bool> session() => offers.startSession(accountId: _account);
  Future<void> notNow() => offers.snooze(accountId: _account);

  group('Moments of value', () {
    for (final trigger in _actions) {
      test('the first ${trigger.name} offers once, without asking the system '
          'by itself', () async {
        expect(await act(trigger), isTrue);
        expect(await act(trigger), isFalse);
        expect(local.requestPermissionCalls, 0);
      });
    }

    test('an offer closed without an answer uses up its kind only', () async {
      expect(await act(NotificationOfferTrigger.requestShared), isTrue);
      now = now.add(_week * 2);
      expect(await act(NotificationOfferTrigger.requestShared), isFalse);
      expect(await act(NotificationOfferTrigger.helpOffered), isTrue);
    });

    test('a dismissal saved without a date does not block offers', () async {
      await settings.setNotificationPromptDismissed(true);
      expect(await act(NotificationOfferTrigger.helpOffered), isTrue);
    });
  });

  group('Third session', () {
    test('only the third session offers', () async {
      expect(await session(), isFalse);
      expect(await session(), isFalse);
      expect(await session(), isTrue);
      await notNow();
      now = now.add(_week * 2);
      expect(await session(), isFalse);
      expect(local.requestPermissionCalls, 0);
    });

    test('no session offer after another moment already offered', () async {
      expect(await session(), isFalse);
      expect(await act(NotificationOfferTrigger.requestShared), isTrue);
      expect(await session(), isFalse);
      now = now.add(_week * 2);
      expect(await session(), isFalse);
      expect(await session(), isFalse);
    });

    test('a snooze still running at the third session holds it back', () async {
      await notNow();
      for (var i = 0; i < 3; i++) {
        expect(await session(), isFalse);
      }
      now = now.add(_week - _second);
      expect(await session(), isFalse);
    });
  });

  group('Snooze after Not now', () {
    test('lasts exactly seven days from the tap', () async {
      expect(await act(NotificationOfferTrigger.requestShared), isTrue);
      now = now.add(const Duration(days: 2));
      await notNow();
      now = now.add(_week - _second);
      expect(await act(NotificationOfferTrigger.helpOffered), isFalse);
      now = now.add(_second);
      // The action during the snooze did not use up its kind.
      expect(await act(NotificationOfferTrigger.helpOffered), isTrue);
    });

    test('a moment during the snooze is not offered later by itself', () async {
      expect(await act(NotificationOfferTrigger.requestShared), isTrue);
      await notNow();
      expect(await act(NotificationOfferTrigger.helpOffered), isFalse);
      now = now.add(_week);
      expect(await session(), isFalse);
      expect(await session(), isFalse);
      expect(await session(), isFalse);
    });

    test('needs a new kind of moment afterwards', () async {
      expect(await act(NotificationOfferTrigger.requestShared), isTrue);
      await notNow();
      now = now.add(const Duration(days: 8));
      expect(await act(NotificationOfferTrigger.requestShared), isFalse);
      expect(await act(NotificationOfferTrigger.helpOffered), isTrue);
    });
  });

  group('Limit', () {
    test('at most three offers per account and device', () async {
      expect(await session(), isFalse);
      expect(await session(), isFalse);
      expect(await session(), isTrue);
      await notNow();
      now = now.add(_week);
      expect(await act(NotificationOfferTrigger.requestShared), isTrue);
      await notNow();
      now = now.add(_week);
      expect(await act(NotificationOfferTrigger.helpOffered), isTrue);
      await notNow();
      now = now.add(_week);
      expect(await act(NotificationOfferTrigger.invitationAccepted), isFalse);
    });

    test('offers closed without an answer count toward the three', () async {
      expect(await session(), isFalse);
      expect(await session(), isFalse);
      expect(await session(), isTrue);
      expect(await act(NotificationOfferTrigger.requestShared), isTrue);
      expect(await act(NotificationOfferTrigger.helpOffered), isTrue);
      now = now.add(_week * 2);
      expect(await act(NotificationOfferTrigger.invitationAccepted), isFalse);
    });

    test('Not now with no offer shown uses up none of the three', () async {
      for (var i = 0; i < 3; i++) {
        await notNow();
        now = now.add(_week);
      }
      for (final trigger in _actions) {
        expect(await act(trigger), isTrue, reason: trigger.name);
      }
    });
  });

  group('Permission already settled', () {
    for (final status in [
      NotificationPermissionStatus.granted,
      NotificationPermissionStatus.denied,
      NotificationPermissionStatus.unsupported,
    ]) {
      test(
        '${status.name}: nothing is offered and no offer is used up',
        () async {
          local.status = status;
          for (final trigger in _actions) {
            expect(await act(trigger), isFalse, reason: trigger.name);
          }
          for (var i = 0; i < 3; i++) {
            expect(await session(), isFalse);
          }
          expect(local.requestPermissionCalls, 0);

          local.status = NotificationPermissionStatus.notDetermined;
          for (final trigger in _actions) {
            expect(await act(trigger), isTrue, reason: trigger.name);
          }
        },
      );
    }

    for (final answer in [
      NotificationPermissionStatus.granted,
      NotificationPermissionStatus.denied,
    ]) {
      test(
        'no later moment offers once Turn on ended in ${answer.name}',
        () async {
          expect(await act(NotificationOfferTrigger.requestShared), isTrue);
          local.status = answer;
          now = now.add(_week * 2);
          expect(await act(NotificationOfferTrigger.helpOffered), isFalse);
          expect(
            await act(NotificationOfferTrigger.invitationAccepted),
            isFalse,
          );
        },
      );
    }
  });
}
