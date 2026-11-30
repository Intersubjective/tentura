import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/constellation/data/gql/_g/constellation_field_requests_fetch.data.gql.dart';
import 'package:tentura/features/constellation/data/model/constellation_field_mapper.dart';
import 'package:tentura/features/constellation/data/repository/constellation_targeted_read_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_label.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';

const _beaconId = 'Bnewfield001';
const _authorId = 'Ufieldauthor1';
const _request = ConstellationRequest(
  id: _beaconId,
  authorId: _authorId,
  title: 'Published without sending',
  status: 0,
);

Map<String, dynamic> _response({String? endAt, String? deadlineDate}) => {
  '__typename': 'query_root',
  'constellationFieldRequests': [
    {
      '__typename': 'v2_ConstellationRequest',
      'id': _beaconId,
      'authorId': _authorId,
      'title': _request.title,
      'status': 0,
      'needs': <String>[],
      'primaryNeedSlug': null,
      'startAt': null,
      'endAt': endAt,
      if (deadlineDate != null) 'deadlineDate': deadlineDate,
      'addressLabel': null,
      'hasCoordinates': false,
      'isMine': false,
      'viewerHasActiveHelpOffer': false,
      'viewerIsRoomParticipant': false,
      'viewerHasForwardEdge': false,
      'helpOfferCount': 0,
      'has_unread': false,
      'coverSource': 0,
      'coverThumb': null,
      'parentBeaconId': null,
      'has_unread': false,
    },
  ],
};

void main() {
  testWidgets('a Constellation label shows the author’s picked deadline', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await initializeDateFormatting('ru');
    const endAt = '2026-06-14T21:00:00Z';
    final sent = <WireSent>[];
    late ConstellationRequest request;

    await tester.runAsync(() async {
      await withRemoteWire(
        {
          'ConstellationFieldRequestsFetch': _response(
            endAt: endAt,
            deadlineDate: '2026-06-15',
          ),
        },
        sent,
        (remote) async {
          final repository = ConstellationTargetedReadRepository(remote);
          request = (await repository.fetchRequests({_beaconId})).single;
        },
        // A GraphQL response only contains the fields selected by the client.
        selectResponse: (query, data) =>
            RegExp(r'\bdeadlineDate\b').hasMatch(query)
            ? data
            : _response(endAt: endAt),
      ).timeout(const Duration(seconds: 10));
    });

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Scaffold(
          body: Center(
            child: ConstellationRequestLabel(
              request: request,
              now: DateTime.utc(2026, 6, 1, 12),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final label = find.textContaining('до 15 июн.');
    expect(label, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
    expect(sent.single.operationName, 'ConstellationFieldRequestsFetch');
  });

  group('A targeted read returns a newly published Request', () {
    test(
      'an authorized empty discovery response produces no Request entities',
      () async {
        final sent = <WireSent>[];
        await withRemoteWire(
          {
            'ConstellationFieldRequestsFetch': {
              '__typename': 'query_root',
              'constellationFieldRequests': <Map<String, dynamic>>[],
            },
          },
          sent,
          (remote) async {
            // The authorized server read excludes non-discoverable rows. The
            // client DTO has no isDiscoverable flag to recheck: an omitted row
            // must remain absent through the actual Ferry/repository boundary.
            final repository = ConstellationTargetedReadRepository(remote);
            expect(
              await repository.fetchRequests({'not-discoverable'}),
              isEmpty,
            );
          },
        );
        expect(sent, hasLength(1));
        expect(sent.single.operationName, 'ConstellationFieldRequestsFetch');
        expect(sent.single.variables['ids'], ['not-discoverable']);
      },
    );

    test('nullable media and scheduling fields survive GraphQL decoding and '
        'domain mapping', () {
      final data = GConstellationFieldRequestsFetchData.fromJson(_response())!;
      final requests = mapConstellationFieldRequestsFetch(
        data.constellationFieldRequests,
      );

      expect(requests, [_request]);
      expect(requests.single.coverThumb, isNull);
      expect(requests.single.needs, isEmpty);
      expect(requests.single.helpOfferCount, 0);
    });

    test(
      'the repository reads the beacon id decoded from the item hint and '
      'returns the new Request without swallowing mapping failures',
      () async {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final invalidation = InvalidationService.forTesting(socket.stream);
        addTearDown(() async {
          await invalidation.dispose();
          await socket.close();
        });
        final pendingHint = invalidation.entityChanges.firstWhere(
          (change) => change.kind == RealtimeEntityKind.constellationItem,
        );
        socket.add({
          'type': 'subscription',
          'path': 'entity_changes',
          'payload': {
            'entity': 'constellation_item',
            'id': _beaconId,
            'event': 'insert',
            'actor_user_id': _authorId,
          },
        });
        final hint = await pendingHint;
        expect(hint.aggregateId, _beaconId);
        expect(hint.operation, RealtimeOperation.insert);

        final sent = <WireSent>[];
        await withRemoteWire(
          {'ConstellationFieldRequestsFetch': _response()},
          sent,
          (remote) async {
            final repository = ConstellationTargetedReadRepository(remote);
            final requests = await repository.fetchRequests({hint.aggregateId});
            expect(requests, [_request]);
          },
        );
        expect(sent, hasLength(1));
        expect(sent.single.operationName, 'ConstellationFieldRequestsFetch');
        expect(sent.single.variables, {
          'ids': [_beaconId],
          'showClosed': false,
          'participatedOnly': false,
        });
      },
    );
  });
}
