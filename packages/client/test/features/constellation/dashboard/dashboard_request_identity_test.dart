@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_identity.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_request_identity.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/entity/field_dashboard.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_agenda.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../../support/phone_surface.dart';
import '../../../support/remote_wire_harness.dart';
import 'dashboard_fixture.dart';

const _loadedAt = '2028-09-11T10:00:00.000Z';
const _thumb = ImageEntity(
  id: 'thumb',
  authorId: 'ego',
  blurHash: 'thumb',
  height: 48,
  width: 48,
);
const _gallery = ImageEntity(
  id: 'gallery',
  authorId: 'ego',
  blurHash: 'gallery',
  height: 64,
  width: 96,
);

Map<String, dynamic> _wireImage(ImageEntity image) => {
  '__typename': 'v2_image',
  'id': image.id,
  'hash': image.blurHash,
  'height': image.height,
  'width': image.width,
  'author_id': image.authorId,
  'created_at': _loadedAt,
};

Map<String, dynamic> _dashboardWireRequest({
  required BeaconCoverSource source,
  String? heroIconId,
  String? heroColorId,
  ImageEntity? thumb,
}) => {
  '__typename': 'v2_ConstellationRequest',
  'id': 'req-dashboard',
  'pinState': null,
  'authorId': 'ego',
  'title': 'Нужны инструменты',
  'status': 0,
  'needs': <String>[],
  'startAt': _loadedAt,
  'endAt': null,
  'deadlineDate': null,
  'lastActivityAt': _loadedAt,
  'addressLabel': 'Сад',
  'hasCoordinates': false,
  'isMine': true,
  'viewerHasActiveHelpOffer': false,
  'viewerIsRoomParticipant': false,
  'viewerHasForwardEdge': false,
  'forwardedById': null,
  'forwardedByName': null,
  'parentBeaconId': null,
  'helpOfferCount': 0,
  'coverSource': source.wireValue,
  'coverThumb': thumb == null ? null : _wireImage(thumb),
  'coverImage': _wireImage(_gallery),
  'heroIconId': heroIconId,
  'heroColorId': heroColorId,
  'has_unread': false,
};

Map<String, dynamic> _fieldWire(List<Map<String, dynamic>> requests) => {
  '__typename': 'query_root',
  'constellationField': {
    '__typename': 'v2_ConstellationField',
    'loadedAt': _loadedAt,
    'context': '',
    'peersCapped': false,
    'requestsCapped': false,
    'directContactIds': <String>[],
    'peers': <dynamic>[],
    'edges': <dynamic>[],
    'requests': requests,
    'posts': <dynamic>[],
    'memberWebs': <dynamic>[],
    'anchorProjection': {
      '__typename': 'v2_ConstellationAnchorProjection',
      'revision': '0',
      'anchors': <dynamic>[],
      'pinnedPeers': <dynamic>[],
      'pinnedRequests': <dynamic>[],
      'supportPeers': <dynamic>[],
      'supportEdges': <dynamic>[],
      'serverFilteredBeaconIds': <String>[],
      'serverFilteredBeaconCount': 0,
    },
  },
};

Map<String, dynamic> _selectResponse(String query, Map<String, dynamic> data) {
  final document = parseString(query);
  final operation = document.definitions
      .whereType<OperationDefinitionNode>()
      .single;
  final fragments = {
    for (final fragment
        in document.definitions.whereType<FragmentDefinitionNode>())
      fragment.name.value: fragment.selectionSet,
  };

  Iterable<FieldNode> fields(SelectionSetNode set) sync* {
    for (final selection in set.selections) {
      switch (selection) {
        case FieldNode():
          yield selection;
        case FragmentSpreadNode():
          yield* fields(fragments[selection.name.value]!);
        case InlineFragmentNode():
          yield* fields(selection.selectionSet);
      }
    }
  }

  Object? project(Object? value, SelectionSetNode? set) {
    if (value == null || set == null) return value;
    if (value is List<Object?>) {
      return value.map((item) => project(item, set)).toList();
    }
    final object = value as Map<String, dynamic>;
    return {
      for (final field in fields(set))
        if (object.containsKey((field.alias ?? field.name).value))
          (field.alias ?? field.name).value: project(
            object[(field.alias ?? field.name).value],
            field.selectionSet,
          ),
    };
  }

  return project(data, operation.selectionSet)! as Map<String, dynamic>;
}

Future<ConstellationRequest> _fetchRequest(Map<String, dynamic> wire) async {
  late ConstellationField field;
  await withRemoteWire(
    {'ConstellationFieldFetch': _fieldWire([wire])},
    [],
    (remote) async {
      field = await ConstellationRepository(remote).fetch();
    },
    selectResponse: _selectResponse,
  );
  return field.requests.single;
}

void main() {
  test('ConstellationFieldFetch maps symbol hero into the request entity', () async {
    final request = await _fetchRequest(
      _dashboardWireRequest(
        source: BeaconCoverSource.symbol,
        heroIconId: 'heart',
        heroColorId: 'green',
      ),
    );
    expect(request.heroIcon, CoverIcon.heart);
    expect(request.heroColor, CoverColor.green);
    expect(
      constellationRequestAsIdentityBeacon(request).identity,
      const BeaconIdentityNeutral(icon: CoverIcon.heart, color: CoverColor.green),
    );
  });

  testWidgets('RU phone: calendar agenda shows the symbol cover', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final request = ConstellationRequest(
      id: 'req-dashboard',
      authorId: 'ego',
      title: 'Нужны инструменты',
      status: 0,
      startAt: DateTime.parse(_loadedAt),
      coverSource: BeaconCoverSource.symbol,
      heroIcon: CoverIcon.heart,
      heroColor: CoverColor.green,
    );
    final entry = DashboardEntry(request: request, author: null, isNew: false);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: CalendarAgenda(entries: [entry], onOpen: (_) {}),
      ),
    );
    await tester.pump();

    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RU phone: calendar agenda shows the photo thumb identity', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final request = ConstellationRequest(
      id: 'req-dashboard',
      authorId: 'ego',
      title: 'Нужны инструменты',
      status: 0,
      startAt: DateTime.parse(_loadedAt),
      coverSource: BeaconCoverSource.photo,
      coverThumb: _thumb,
      coverImage: _gallery,
    );
    final entry = DashboardEntry(request: request, author: null, isNew: false);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: CalendarAgenda(entries: [entry], onOpen: (_) {}),
      ),
    );
    await tester.pump();

    final tile = tester.widget<BeaconIdentityTile>(
      find.byType(BeaconIdentityTile),
    );
    expect(tile.beacon.identity, BeaconIdentityPhoto(_thumb));
  });
}