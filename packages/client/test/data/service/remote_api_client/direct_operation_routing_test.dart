// tentura-9f0 landing gate acceptance (trial merge tentura-rsm)

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/service/remote_api_client/build_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/auth/domain/exception.dart';
import 'package:tentura/features/beacon_lobby/data/gql/_g/beacon_lobby.req.gql.dart';
import 'package:tentura/features/beacon_lobby/domain/exception/beacon_lobby_exception.dart';
import 'package:tentura/features/constellation/data/gql/_g/constellation_viewer_relations.req.gql.dart';
import 'package:tentura/features/people_tags/data/gql/_g/person_tags.req.gql.dart';

import '../../../support/activity_quiet_forwards_contract.dart';
import '../../../support/client_retirement_scan.dart';
import '../../../support/quiet_forwards_contract.dart';

// tentura-n59 landing gate acceptance (chat read receipts)

void main() {
  test(
    'Without retired capabilities, only hierarchy permissions still route directly among these operations',
    () {
      expect(isTenturaDirectOperation('BeaconHierarchyCapabilities'), isTrue);
      expect(retiredOperations.where(isTenturaDirectOperation), isEmpty);
    },
  );
  group('direct V2 operation routing', () {
    test('BeaconStageImage and BeaconSetMedia are routed to Tentura V2', () {
      expect(isTenturaDirectOperation('BeaconStageImage'), isTrue);
      expect(isTenturaDirectOperation('BeaconSetMedia'), isTrue);
      expect(isTenturaDirectOperation('BeaconAddImage'), isTrue);
    });

    test('the server-served invitation TTL lookup routes to Tentura V2', () {
      expect(isTenturaDirectOperation('InvitationTtl'), isTrue);
    });

    test('the effective account limits query routes to Tentura V2', () {
      expect(isTenturaDirectOperation('MyEffectiveLimits'), isTrue);
    });

    test('beaconSetCover is not a supported operation name', () {
      expect(isTenturaDirectOperation('BeaconSetCover'), isFalse);
      expect(isTenturaDirectOperation('beaconSetCover'), isFalse);
    });

    test('invitation setup operations route to Tentura V2', () {
      const operationNames = [
        'PersonFriendContextBatch',
        'InvitePromptStates',
        'InviteSeedPromptState',
        'InviteSeedPromptAnswer',
        'InviteSeedPromptSkip',
      ];
      for (final name in operationNames) {
        expect(isTenturaDirectOperation(name), isTrue, reason: name);
      }
    });

    test('availability profile commands route to Tentura V2', () {
      const operationNames = [
        'UserAvailabilitySetLimited',
        'UserAvailabilityPause',
        'UserAvailabilityResume',
      ];
      for (final name in operationNames) {
        expect(isTenturaDirectOperation(name), isTrue, reason: name);
      }
    });

    test('Field constellation reads route to Tentura V2 (#671, #1046)', () {
      const operationNames = [
        'ConstellationFieldRequestsFetch',
        'FieldSearch',
        'FieldHiddenItems',
        'PersonFieldItems',
        'BeaconMemberWebs',
      ];
      for (final name in operationNames) {
        expect(isTenturaDirectOperation(name), isTrue, reason: name);
      }
    });

    test('the Field activity read routes to Tentura V2', () {
      expect(isTenturaDirectOperation('ConstellationActivityFetch'), isTrue);
    });

    test('the tag magnet read and writes route to Tentura V2', () {
      for (final name in const [
        'ConstellationTagMagnets',
        'ConstellationTagMagnetUpsert',
        'ConstellationTagMagnetRemove',
      ]) {
        expect(isTenturaDirectOperation(name), isTrue, reason: name);
      }
    });

    test('ForwardCandidatesFetch routes to Tentura V2', () {
      expect(isTenturaDirectOperation('ForwardCandidatesFetch'), isTrue);
    });

    test('ForwardCandidateContextFetch routes to Tentura V2', () {
      expect(isTenturaDirectOperation('ForwardCandidateContextFetch'), isTrue);
    });

    test('PersonSharedContexts routes to Tentura V2', () {
      expect(isTenturaDirectOperation('PersonSharedContexts'), isTrue);
    });

    test('Activity coalesce attention ops route to Tentura V2', () {
      expect(isTenturaDirectOperation('ActivityOffersV2'), isTrue);
      expect(isTenturaDirectOperation('ActivityAttention'), isTrue);
    });

    test('the Quiet list of Activity routes to Tentura V2', () {
      expect(isTenturaDirectOperation(QuietPageWire.document), isTrue);
    });

    test('BeaconRoomReadWatermarks routes to Tentura V2', () {
      expect(isTenturaDirectOperation('BeaconRoomReadWatermarks'), isTrue);
    });

    test('MarkBeaconPeopleSeen routes to Tentura V2', () {
      expect(isTenturaDirectOperation('MarkBeaconPeopleSeen'), isTrue);
    });

    test('post bud and author-invite operations route to Tentura V2', () {
      const operationNames = [
        'PostBudFromPost',
        'PostBudInviteCandidates',
        'AuthorInviteCreate',
        'AuthorInviteAccept',
        'AuthorInviteDecline',
        'AuthorInviteRevertDecline',
        'AuthorInviteWithdraw',
        'MyPendingAuthorInvites',
        'BeaconAuthorInvites',
        'BeaconBudObservers',
      ];
      for (final name in operationNames) {
        expect(isTenturaDirectOperation(name), isTrue, reason: name);
      }
    });

    test('noisy-wall preference operations route to Tentura V2', () {
      expect(isTenturaDirectOperation('NoisyWallEnabled'), isTrue);
      expect(isTenturaDirectOperation('SetNoisyWallEnabled'), isTrue);
    });

    test('quiet-forwards read and changes route to Tentura V2', () {
      for (final call in QuietWire.all) {
        expect(
          isTenturaDirectOperation(call.document),
          isTrue,
          reason: call.document,
        );
      }
    });

    test('a table read stays on Hasura (its people have no V2 field)', () {
      expect(isTenturaDirectOperation('ConstellationViewerRelations'), isFalse);
    });
  });

  // These went through Hasura until the list was generated.
  group('operations that moved from Hasura to V2', () {
    late List<String> paths;
    late http.Response Function() answer;

    Future<void> send(OperationRequest<dynamic, dynamic> request) async {
      final client = await buildClient(
        params: (
          apiEndpointUrl: 'https://example.test/api/v1/graphql',
          apiEndpointUrlV2: 'https://example.test/api/v2/graphql',
          userAgent: 'test',
          requestTimeout: const Duration(seconds: 1),
        ),
        getToken: () async => 'test-token',
        httpClient: MockClient((request) async {
          paths.add(request.url.path);
          return answer();
        }),
      );
      addTearDown(client.dispose);
      final response = await client.request(request).first;
      response.dataOrThrow(label: 'moved');
    }

    http.Response coded(int code, [Map<String, Object?> extra = const {}]) =>
        http.Response(
          jsonEncode({
            'errors': [
              {
                'message': 'refused',
                'extensions': {'code': '$code', 'path': '', ...extra},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );

    setUp(() => paths = []);
    tearDown(() => expect(paths, everyElement('/api/v2/graphql')));

    test('keep their typed domain errors', () async {
      answer = () => coded(BeaconLobbyUnavailableException.codeNumber);
      await expectLater(
        send(GBeaconLobbyAccessReq((b) => b.vars.beaconId = 'B1')),
        throwsA(isA<BeaconLobbyUnavailableException>()),
      );
      expect(paths, hasLength(1));
    });

    test('report a revoked session as a lost session', () async {
      answer = () => http.Response('', 401);
      await expectLater(
        send(GPersonTagsReq()),
        throwsA(isA<AuthSessionLostException>()),
      );
      expect(paths, hasLength(1));
    });

    test('a table read is answered by Hasura', () async {
      answer = () => http.Response(
        jsonEncode({
          'data': {'user': <Object>[]},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
      await send(
        GConstellationViewerRelationsReq((b) => b.vars.ids.add('U1')),
      );
      expect(paths, ['/api/v1/graphql']);
      paths.clear();
    });
  });
}
