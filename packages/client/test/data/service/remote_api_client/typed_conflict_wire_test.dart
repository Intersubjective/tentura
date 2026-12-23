import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/service/remote_api_client/build_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/beacon_threads/data/gql/_g/beacon_fact_card_pin.req.gql.dart';
import 'package:tentura/features/beacon_threads/data/gql/_g/room_now_line_update.req.gql.dart';
import 'package:tentura/features/beacon_threads/domain/exception/beacon_fact_already_pinned_exception.dart';
import 'package:tentura/features/beacon_threads/domain/exception/now_line_changed_exception.dart';

/// Conflicts that carry data for the screen (the newer line, the existing
/// fact) must cross the link chain as their own type: callers catch them by
/// type, and a flattened `RemoteApiException` only shows a message.
void main() {
  Future<void> send(
    OperationRequest<dynamic, dynamic> request,
    Map<String, Object?> extensions,
  ) async {
    final client = await buildClient(
      params: (
        apiEndpointUrl: 'https://example.test/api/v1/graphql',
        apiEndpointUrlV2: 'https://example.test/api/v2/graphql',
        userAgent: 'test',
        requestTimeout: const Duration(seconds: 1),
      ),
      getToken: () async => 'test-token',
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'errors': [
              {'message': 'conflict', 'extensions': extensions},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    addTearDown(client.dispose);
    (await client.request(request).first).dataOrThrow(label: 'conflict');
  }

  test('a next step changed by someone else keeps the newer line', () async {
    await expectLater(
      send(
        GRoomNowLineUpdateReq(
          (b) => b.vars
            ..beaconId = 'B1'
            ..text = 'mine'
            ..baseRevision = 2,
        ),
        {
          'code': '${NowLineChangedException.codeNumber}',
          'currentLine': 'saved elsewhere',
          'currentRevision': 3,
          'updatedBy': 'U1',
        },
      ),
      throwsA(
        isA<NowLineChangedException>()
            .having((e) => e.currentLine, 'line', 'saved elsewhere')
            .having((e) => e.currentRevision, 'revision', 3)
            .having((e) => e.updatedBy, 'author', 'U1'),
      ),
    );
  });

  test('a fact that is already pinned names the existing card', () async {
    await expectLater(
      send(
        GBeaconFactCardPinReq(
          (b) => b.vars
            ..beaconId = 'B1'
            ..factText = 'text'
            ..visibility = 0,
        ),
        {
          'code': '${BeaconFactAlreadyPinnedException.codeNumber}',
          'factCardId': 'F1',
        },
      ),
      throwsA(
        isA<BeaconFactAlreadyPinnedException>().having(
          (e) => e.factCardId,
          'card',
          'F1',
        ),
      ),
    );
  });
}
