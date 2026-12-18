import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_view/beacon_view_case_test_support.dart';

const _ego = Profile(id: 'ego', displayName: 'Ego');
const _id = 'req-a';

/// The server behind `/api`: while down, every GraphQL request fails on
/// transport the way an aborted browser fetch does.
final class _Server {
  final operations = <String>[];

  int count(String operation) =>
      operations.where((name) => name == operation).length;

  http.Client createClient() => MockClient((request) async {
    if (request.url.path.endsWith('/session/access-token')) {
      return http.Response(
        jsonEncode({
          'subject': _ego.id,
          'access_token': 'test-token',
          'expires_in': 3600,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    operations.add(payload['operationName'] as String);
    throw http.ClientException('Failed to fetch', request.url);
  });
}

void main() {
  testWidgets(
    'a failed offer from Request detail reports the transport error',
    (
      tester,
    ) async {
      final getIt = GetIt.I;
      if (!getIt.isRegistered<Logger>()) {
        getIt.registerSingleton<Logger>(Logger('test'));
      }
      final reachability = NetworkReachability.forTesting();
      getIt
        ..registerSingleton<NetworkReachabilityPort>(reachability)
        ..registerSingleton<NetworkReachability>(reachability);
      addTearDown(getIt.reset);
      final server = _Server();
      final effects = FakeUiEffectPort();
      final screen = ScreenCubit.local(effects);
      addTearDown(screen.close);
      final strings = lookupL10n(const Locale('en'));
      await http.runWithClient(() async {
        final cubit = (await tester.runAsync(() async {
          final repo = TrackingBeaconRepository()
            ..fetchByIdHandler = (_) async => Beacon.empty.copyWith(
              id: _id,
              title: 'Need tools',
              author: const Profile(id: 'author', displayName: 'Ann'),
              status: BeaconStatus.open,
              canReadContent: true,
            );
          final realtime = buildTestRealtimeSync();
          final remote = RemoteApiService(
            const Env(),
            const WebSocketClientRealtimeSocketFactory(),
            reachability: reachability,
          );
          addTearDown(repo.dispose);
          addTearDown(realtime.port.dispose);
          addTearDown(remote.close);
          await remote.setSessionAuth();
          final cubit = BeaconViewCubit(
            id: _id,
            myProfile: _ego,
            beaconViewCase: buildTestBeaconViewCase(
              beaconRepo: repo,
              forward: ForwardRepository(remote, repo, realtime.port),
            ),
            effects: effects,
          );
          addTearDown(cubit.close);
          if (!cubit.state.beaconContextLoaded) {
            await cubit.stream
                .firstWhere((s) => s.beaconContextLoaded)
                .timeout(const Duration(seconds: 5));
          }
          return cubit;
        }))!;
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: TenturaTheme.light(),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: Scaffold(
                body: BeaconShowcaseSurface(
                  beaconViewCubit: cubit,
                  screenCubit: screen,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(strings.labelOfferHelp).hitTestable());
        await tester.pumpAndSettle();
        final message = find.byKey(TestIds.key(TestIds.helpOfferMessage));
        await tester.enterText(message, 'I can lend a drill');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(TestIds.key(TestIds.helpOfferSubmit)));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(server.count('BeaconOfferHelp'), 1);
        expect(message, findsOneWidget);
        expect(
          find.text(strings.errorGenericAction, findRichText: true),
          findsNothing,
        );
        expect(
          effects.emitted.whereType<ShowError>().map((e) => e.error),
          contains(isA<ConnectionUplinkException>()),
        );
      }, server.createClient);
    },
  );
}
