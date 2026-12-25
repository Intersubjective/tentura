@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/service/oidc/google_oidc_service.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/port/beacon_access_guard.dart';
import 'package:tentura_server/domain/port/room_message_snapshot_lookup_port.dart';
import 'package:tentura_server/domain/port/beacon_people_seen_repository_port.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/port/forward_candidate_context_repository_port.dart';
import 'package:tentura_server/domain/port/oidc_provider_lookup.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/use_case/beacon_people_seen_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/forward_candidate_context_case.dart';

import '../support/smoke_env.dart';

/// Boots prod/dev DI graphs end-to-end. Requires Postgres; excluded from CI
/// (`dart test --exclude-tags pg`).
void main() {
  for (final entry in [
    ('prod', smokeProdEnv()),
    ('dev', smokeDevEnv()),
  ]) {
    test('DI graph resolves under ${entry.$1}', () async {
      addTearDown(() async => getIt.reset());

      await configureDependencies(entry.$2);

      // Eager singleton — failed on c3ed42c7 dual-@LazySingleton bug.
      expect(getIt.get<BeaconRoomCase>(), isNotNull);

      // Registration-only path: no live Postgres (CI). TaskWorker and
      // PgNotificationService connect on factory create — skip those unless PG
      // is reachable.
      await getIt.allReady(ignorePendingAsyncCreation: true);

      expect(getIt.isRegistered<BeaconRoomCase>(), isTrue);
      expect(getIt.isRegistered<BeaconPeopleSeenCase>(), isTrue);
      expect(getIt.isRegistered<RootRouter>(), isTrue);
      expect(getIt.isRegistered<BeaconRoomRepositoryPort>(), isTrue);
      expect(getIt.isRegistered<BeaconPeopleSeenRepositoryPort>(), isTrue);
      expect(getIt.isRegistered<BeaconAccessGuard>(), isTrue);
      expect(getIt.isRegistered<RoomMessageSnapshotLookupPort>(), isTrue);
      expect(
        getIt.isRegistered<ForwardCandidateContextRepositoryPort>(),
        isTrue,
      );
      expect(getIt.isRegistered<ForwardCandidateContextCase>(), isTrue);

      if (await smokePostgresReachable(entry.$2)) {
        await getIt.allReady();
        expect(await getIt.getAsync<BeaconRoomCase>(), isNotNull);
        expect(await getIt.getAsync<RootRouter>(), isNotNull);
      }
    });

    test('the Google sign-in provider is found by id under ${entry.$1}',
        () async {
      addTearDown(() async => getIt.reset());

      await configureDependencies(entry.$2);

      expect(getIt.get<OidcProviderPort>(), isA<GoogleOidcService>());
      expect(
        getIt.get<OidcProviderLookup>().byId(OidcProviderId.google),
        isA<GoogleOidcService>().having(
          (provider) => provider.id,
          'id',
          OidcProviderId.google,
        ),
      );
    });
  }
}
