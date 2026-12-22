import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart' show SizedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/data/service/remote_api_service.dart'
    show WebSocketState;
import 'package:tentura/data/service/user_presence_service.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/constellation_presence.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/constellation_store_fixture.dart';
import '../../../support/remote_wire_harness.dart';

const statusViewer = Profile(id: 'Uviewer000001', displayName: 'Ира');
const statusContact = 'Ucontact00001';
const statusBond = 'Ubond00000001';
const statusOffMapBond = 'Ubond00000002';
const statusVisibleNonContact = 'Uvisible00001';
const statusTemporary = 'Utemp00000001';
const statusPhantom = 'PH000000000001';
const statusBondName = 'Борис';
final _now = DateTime.utc(2026, 12, 21, 12);

final class FieldPresenceWire {
  FieldPresenceWire() {
    service = UserPresenceService.forTesting(
      messages: _messages.stream,
      connectionState: const Stream<WebSocketState>.empty(),
      send: (raw) => sent.add(jsonDecode(raw) as Map<String, dynamic>),
    );
  }

  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  final sent = <Map<String, dynamic>>[];
  late final UserPresenceService service;

  void push(String id, String status) => pushBatch({id: status});

  void pushBatch(Map<String, String> statuses) => _messages.add({
    'type': 'subscription',
    'path': 'user_presence',
    'payload': {
      'intent': 'watch_updates',
      'events': [
        for (final entry in statuses.entries)
          {'user_id': entry.key, 'status': entry.value},
      ],
    },
  });

  Future<void> close() async {
    await service.dispose();
    await _messages.close();
  }
}

Matcher watchingFieldPeers(Set<String> ids) => allOf(
  containsPair('type', 'subscription'),
  containsPair('path', 'user_presence'),
  containsPair(
    'payload',
    allOf(
      containsPair('intent', 'watch_updates'),
      containsPair('params', containsPair('peer_ids', unorderedEquals(ids))),
    ),
  ),
);

Map<String, Object?> _peer(String id, String name, String membership) => {
  '__typename': 'v2_ConstellationPeer',
  'id': id,
  'displayName': name,
  'contactOnly': false,
  'presence': membership,
  'temporaryBeaconId': membership == 'temporary' ? 'Btemp00000001' : null,
  'bondContexts': [
    if (membership == 'bond')
      {
        '__typename': 'v2_ConstellationBondContext',
        'beaconId': 'Bshared000001',
        'title': 'Сад',
      },
  ],
  'handle': null,
  'image': null,
  'pinState': null,
  'isNew': false,
};

Map<String, Object?> _post(String id, String author) => {
  '__typename': 'v2_ConstellationPost',
  'id': id,
  'authorId': author,
  'lastActivityAt': _now.toIso8601String(),
  'expiresAt': null,
  'coverThumb': null,
  'rootExcerpt': 'Сад',
  'status': 0,
  'isPinned': false,
  'hiddenReachCount': 0,
  'has_unread': false,
};

const statusContactName = 'Анна';
final statusContacts = {
  statusContact: statusContactName,
  for (var i = 2; i <= 16; i++)
    'Ucontact${i.toString().padLeft(5, '0')}': 'Друг $i',
};

Map<String, dynamic> fieldStatusResponse({
  bool mixed = false,
  bool many = false,
  Set<String> omitContacts = const {},
  String viewerId = 'Uviewer000001',
}) {
  final data = constellationFieldWire(
    now: _now,
    viewerId: viewerId,
    contacts: {
      for (final entry in statusContacts.entries)
        if ((many || entry.key == statusContact) &&
            !omitContacts.contains(entry.key))
          entry.key: entry.value,
    },
    phantoms: [
      if (mixed) constellationPhantomWire(statusPhantom, 'Лена', now: _now),
    ],
  );
  final field = data['constellationField'] as Map<String, dynamic>;
  field['peers'] = [
    ...field['peers'] as List<Object?>,
    _peer(statusBond, statusBondName, 'bond'),
    if (mixed) ...[
      _peer(statusOffMapBond, 'Дима', 'bond'),
      _peer(statusVisibleNonContact, 'Вера', 'visible'),
      _peer(statusTemporary, 'Таня', 'temporary'),
    ],
  ];
  // The mapped bond person is two trust hops away, not a direct contact.
  field['edges'] = [
    ...field['edges'] as List<Object?>,
    {
      '__typename': 'v2_ConstellationEdge',
      'src': statusContact,
      'dst': statusBond,
      'tier': 1,
    },
  ];
  if (mixed) {
    field['posts'] = [
      _post('Bpost00000001', statusBond),
      _post('Bpost00000002', statusTemporary),
      _post('Bpost00000003', statusVisibleNonContact),
      _post('Bpost00000004', viewerId),
    ];
  }
  return data;
}

Set<String> fieldStatusWatchIds(ConstellationState state) =>
    constellationPresenceWatchIds(
      field: state.field,
      composition: state.composition,
      viewerId: statusViewer.id,
    );

Future<void> withFieldStatus(
  WidgetTester tester,
  Future<void> Function(ConstellationCubit, FieldPresenceWire, List<WireSent>)
  exercise, {
  bool mixed = false,
  bool browser = false,
  bool many = false,
}) async {
  await tester.runAsync(() async {
    final requests = <WireSent>[];
    await withRemoteWire(
      {
        'ConstellationFieldFetch': fieldStatusResponse(
          mixed: mixed,
          many: many,
        ),
      },
      requests,
      (remote) async {
        final store = ConstellationStoreFixture(
          ConstellationRepository(remote),
          accountId: statusViewer.id,
          now: () => _now,
        ).store;
        final cubit = ConstellationCubit(
          case_: store,
          viewer: statusViewer,
          loadOnCreate: false,
          // Keep the bond person without content off the composed map.
          fieldMembershipV2Enabled: !mixed,
        );
        final wire = FieldPresenceWire();
        try {
          await cubit.load().timeout(const Duration(seconds: 5));
          expect(cubit.state.loadError, isNull);
          expect(
            cubit.state.field!.directContactIds,
            isNot(contains(statusBond)),
          );
          expect(
            cubit.state.composition!.eligiblePersonIds,
            contains(statusBond),
          );
          await exercise(cubit, wire, requests);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await cubit.close();
          await wire.close();
        }
      },
      useSeedAuth: browser,
    );
  });
}
