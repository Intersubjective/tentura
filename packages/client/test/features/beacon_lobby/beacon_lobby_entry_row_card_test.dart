import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_lobby/data/repository/beacon_lobby_repository.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/request_card_localized_copy.dart';
import 'fake_lobby_port.dart';

const _requestId = 'request-questions';
const _audienceEn =
    'Request access does not always include access to Questions';
const _audienceRu = 'Доступ к запросу не всегда даёт доступ к вопросам';

Map<String, Map<String, Object?>> _accessWire(int messageCount) => {
  'BeaconLobbyAccess': {
    '__typename': 'query_root',
    'BeaconLobbyAccess': {
      '__typename': 'BeaconLobbyAccess',
      'beaconId': _requestId,
      'canRead': true,
      'canPost': true,
      'messageCount': messageCount,
      'unreadCount': 0,
      'readOnlyReason': null,
      'isHelper': false,
      'takesOffers': true,
    },
  },
};

Future<void> _pumpRow(
  WidgetTester tester,
  BeaconLobbyCase lobbyCase, {
  bool isAuthor = false,
  bool prominent = false,
  Locale locale = const Locale('en'),
}) async {
  GetIt.I.registerSingleton<BeaconLobbyCase>(lobbyCase);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: BeaconLobbyEntryRow(
          beaconId: _requestId,
          isAuthor: isAuthor,
          prominent: prominent,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectBadge(WidgetTester tester, int count, {required bool attention}) {
  final badge = find.byType(TenturaCountBadge);
  expect(badge, findsOneWidget);
  expect(
    find.descendant(of: badge, matching: find.text('$count')),
    findsOneWidget,
  );
  final tt = tester.element(badge).tt;
  final background = tester.widget<DecoratedBox>(
    find.descendant(of: badge, matching: find.byType(DecoratedBox)).first,
  );
  expect(
    (background.decoration as BoxDecoration).color,
    attention ? tt.attentionCounter : tt.neutralCounter,
  );
  expect(find.text(_audienceEn), findsNothing);
}

void main() {
  late FakeRealtimeSyncPort sync;
  setUp(() => sync = FakeRealtimeSyncPort());
  tearDown(() async {
    await GetIt.I.reset();
    await sync.dispose();
  });

  testWidgets('the server Questions total is shown as a neutral count badge', (
    tester,
  ) async {
    final sent = <WireSent>[];
    await withRemoteWire(
      _accessWire(3),
      sent,
      (remote) async {
        await _pumpRow(
          tester,
          BeaconLobbyCase(
            BeaconLobbyRepository(remote),
            RealtimeSyncCase(sync),
          ),
        );
        expect(sent.single.variables['beaconId'], _requestId);
        expect(find.text('Questions'), findsOneWidget);
        _expectBadge(tester, 3, attention: false);
      },
    );
  });

  for (final (label, author, unread, attention) in [
    ('author with unread questions', true, 2, true),
    ('author with no unread questions', true, 0, false),
    ('recipient with unread questions', false, 2, false),
  ]) {
    testWidgets(
      '$label sees the total in ${attention ? 'attention' : 'neutral'} tone',
      (tester) async {
        final port = FakeLobbyPort(viewerId: 'viewer')
          ..accessAnswer = BeaconLobbyAccess(
            canRead: true,
            canPost: true,
            messageCount: 5,
            unreadCount: unread,
          );
        await _pumpRow(tester, lobbyCaseFor(port, sync), isAuthor: author);
        _expectBadge(tester, 5, attention: attention);
      },
    );
  }

  for (final (language, audience) in [
    ('en', _audienceEn),
    ('ru', _audienceRu),
  ]) {
    testWidgets(
      'empty Questions opens the room and explains its audience in $language without a badge',
      (tester) async {
        final navigator = registerFakeAppNavigator();
        await usePhoneSurface(tester);
        await withRemoteWire(_accessWire(0), [], (remote) async {
          await _pumpRow(
            tester,
            BeaconLobbyCase(
              BeaconLobbyRepository(remote),
              RealtimeSyncCase(sync),
            ),
            locale: Locale(language),
          );
          final entry = find.byKey(BeaconLobbyEntryRow.entryKey);
          expect(entry, findsOneWidget);
          await tester.tap(entry);
          await tester.pumpAndSettle();
          expect(navigator.intents, [
            const NavIntent('openBeaconLobby', {'beaconId': _requestId}),
          ]);
          expect(find.byType(TenturaCountBadge), findsNothing);
          expect(
            find.descendant(of: entry, matching: find.text(audience)),
            findsOneWidget,
          );
          expect(
            RequestCardCopy.requestQuestionsAudience.text(Locale(language)),
            audience,
          );
          expect(tester.takeException(), isNull);
        });
      },
    );
  }

  testWidgets('prominent card with messages opens Questions', (tester) async {
    final navigator = registerFakeAppNavigator();
    final port = FakeLobbyPort(viewerId: 'viewer')
      ..accessAnswer = const BeaconLobbyAccess(
        canRead: true,
        canPost: true,
        messageCount: 4,
      );
    await _pumpRow(
      tester,
      lobbyCaseFor(port, sync),
      prominent: true,
    );
    await tester.tap(find.byKey(BeaconLobbyEntryRow.entryKey));
    await tester.pumpAndSettle();
    expect(navigator.intents, [
      const NavIntent('openBeaconLobby', {'beaconId': _requestId}),
    ]);
  });

  testWidgets('prominent card shows unread count in the count line, not total',
      (tester) async {
    final port = FakeLobbyPort(viewerId: 'viewer')
      ..accessAnswer = const BeaconLobbyAccess(
        canRead: true,
        canPost: true,
        messageCount: 9,
        unreadCount: 2,
      );
    await _pumpRow(
      tester,
      lobbyCaseFor(port, sync),
      prominent: true,
    );
    expect(find.text('2 new'), findsOneWidget);
    expect(find.text('9 messages'), findsNothing);
  });

  testWidgets('returning from Questions reloads the entry counts', (
    tester,
  ) async {
    final port = FakeLobbyPort(viewerId: 'viewer')
      ..accessAnswer = const BeaconLobbyAccess(
        canRead: true,
        canPost: true,
        messageCount: 2,
      );
    final navigator = _ReloadNavigator(port);
    if (GetIt.I.isRegistered<AppNavigator>()) {
      await GetIt.I.unregister<AppNavigator>();
    }
    GetIt.I
      ..registerSingleton<AppNavigator>(navigator)
      ..registerSingleton<BeaconLobbyCase>(lobbyCaseFor(port, sync));
    addTearDown(() async {
      if (GetIt.I.isRegistered<AppNavigator>(instance: navigator)) {
        await GetIt.I.unregister<AppNavigator>(instance: navigator);
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(
          body: BeaconLobbyEntryRow(beaconId: _requestId, prominent: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l10n = lookupL10n(const Locale('en'));
    expect(find.text(l10n.beaconLobbyEntryCount(2)), findsOneWidget);
    final accessReads = port.calls.where((c) => c == 'access').length;
    await tester.tap(find.byKey(BeaconLobbyEntryRow.entryKey));
    await tester.pumpAndSettle();
    expect(port.messageCount, 6);
    expect(
      port.calls.where((c) => c == 'access').length,
      greaterThan(accessReads),
    );
    expect(find.text(l10n.beaconLobbyEntryCount(6)), findsOneWidget);
  });
}

/// Simulates returning from Questions with a higher server count.
final class _ReloadNavigator extends FakeAppNavigator {
  _ReloadNavigator(this.port);

  final FakeLobbyPort port;

  @override
  Future<void> openBeaconLobby(String beaconId) async {
    await super.openBeaconLobby(beaconId);
    port.messageCount = 6;
    port.accessAnswer = const BeaconLobbyAccess(
      canRead: true,
      canPost: true,
      messageCount: 6,
    );
  }
}
