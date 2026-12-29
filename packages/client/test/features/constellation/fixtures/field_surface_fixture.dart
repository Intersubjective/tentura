import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/constellation_store_fixture.dart';
import '../../../support/remote_wire_harness.dart';
import 'constellation_reference_fixture.dart';

const fieldContactId = 'Uanna00000001';
const fieldOtherId = 'Uivan00000001';
const fieldPrivateName = 'Аня К.';
const fieldContactName = 'Анна';
const _privateId = 'PH0123456789ab';
const _viewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');

Finder _related(Finder keyed, Finder component) {
  final matches = {
    ...find
        .descendant(of: keyed, matching: component, matchRoot: true)
        .evaluate(),
    ...find.ancestor(of: keyed, matching: component).evaluate(),
  };
  return find.byElementPredicate(matches.contains);
}

Finder noticeForKey(String key) {
  final keyed = find.byKey(Key(key));
  expect(keyed, findsOneWidget);
  return _related(keyed, find.byType(TenturaNotice));
}

Map<String, dynamic> _request(
  String id,
  String author,
  String title,
  DateTime now, {
  int status = 0,
}) => {
  '__typename': 'v2_ConstellationRequest',
  'id': id,
  'authorId': author,
  'title': title,
  'status': status,
  'needs': ['physical_help'],
  'primaryNeedSlug': 'physical_help',
  'endAt': now.add(const Duration(days: 30)).toIso8601String(),
  'lastActivityAt': now.toIso8601String(),
  'hasCoordinates': false,
  'isMine': false,
  'viewerHasActiveHelpOffer': false,
  'viewerIsRoomParticipant': false,
  'viewerHasForwardEdge': false,
  'helpOfferCount': 0,
  'coverSource': 0,
  'has_unread': false,
};

/// Use the actual Field read and graph widgets, with only HTTP and the clock
/// replaced, so every displayed row comes from the same snapshot as the map.
Future<void> withFieldSurface(
  WidgetTester tester,
  Future<void> Function(ConstellationCubit) body, {
  Size size = const Size(1440, 900),
  Locale locale = const Locale('en'),
  ThemeData? theme,
  TextScaler textScaler = TextScaler.noScaling,
  int contactRequestCount = 2,
  bool includePost = true,
  bool capped = false,
  bool hint = false,

  Map<String, int> requestStatusById = const {},
}) async {
  final now = DateTime.now().toUtc();
  final response = constellationFieldWire(
    now: now,
    viewerId: _viewer.id,
    contacts: const {fieldContactId: fieldContactName, fieldOtherId: 'Иван'},
    phantoms: [
      if (hint)
        constellationPhantomWire(_privateId, fieldPrivateName, now: now),
    ],
  );
  (response['constellationField'] as Map<String, dynamic>)
    ..['directContactIds'] = [fieldContactId]
    ..['peersCapped'] = capped
    ..['requestsCapped'] = capped
    ..['requests'] = [
      for (var i = 1; i <= contactRequestCount; i++)
        _request(
          'anna-$i',
          fieldContactId,
          'Нужна помощь $i',
          now,
          status: requestStatusById['anna-$i'] ?? 0,
        ),
      _request(
        'ivan-1',
        fieldOtherId,
        'Нужны инструменты',
        now,
        status: requestStatusById['ivan-1'] ?? 0,
      ),
    ]
    ..['posts'] = [
      if (includePost)
        {
          '__typename': 'v2_ConstellationPost',
          'id': 'anna-post',
          'authorId': fieldContactId,
          'lastActivityAt': now.toIso8601String(),
          'expiresAt': now.add(const Duration(hours: 12)).toIso8601String(),
          'status': 0,
          'rootExcerpt': 'Встречаемся завтра',
          'isPinned': false,
          'hiddenReachCount': 0,
          'has_unread': false,
        },
    ]
    ..['linkHints'] = [
      if (hint)
        {
          '__typename': 'v2_ConstellationLinkHint',
          'phantomId': _privateId,
          'userId': fieldContactId,
        },
    ];
  final sent = <WireSent>[];
  await withRemoteWire({'ConstellationFieldFetch': response}, sent, (
    remote,
  ) async {
    final store = ConstellationStoreFixture(
      ConstellationRepository(remote),
      accountId: _viewer.id,
      now: () => now,
    );
    final cubit = store.createCubit(viewer: _viewer);
    if (hint) {
      GetIt.I.pushNewScope(
        init: (scope) {
          scope.registerSingleton<PhantomRepositoryPort>(
            PhantomRepository(remote),
          );
        },
      );
    }
    try {
      await cubit.load().timeout(const Duration(seconds: 10));
      expect(cubit.state.loadError, isNull);
      expect(
        sent.map((request) => request.operationName),
        contains('ConstellationFieldFetch'),
      );
      await pumpConstellationBody(
        tester,
        cubit,
        size: size,
        locale: locale,
        theme: theme,
        textScaler: textScaler,
        disableAnimations: true,
      );
      await tester.pumpAndSettle();
      await body(cubit);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await cubit.close();
      if (hint) await GetIt.I.popScope();
    }
  });
}
