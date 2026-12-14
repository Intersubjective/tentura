import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/data/service/user_presence_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'help_offer_author_seen_test_support.dart';
import 'people_section_finders.dart';

const _requestId = 'Brequest00001';
const _authorId = 'Uauthor000001';
const _authorName = 'Анна';
const _author = Profile(id: _authorId, displayName: _authorName);
const _viewer = Profile(id: 'Uviewer000001', displayName: 'Омар');
const _deadline = Duration(seconds: 5);
final _createdAt = DateTime.utc(2026, 10, 20, 12);

const _emptyAggregate = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};
const _admittedHelpers = [
  {
    '__typename': 'beacon_help_offer',
    'user': {
      '__typename': 'user',
      'id': 'Uviewer000001',
      'display_name': 'Омар',
      'description': '',
    },
  },
];

Map<String, Map<String, dynamic>> _requestResponses() => {
  'BeaconFetchById': {
    '__typename': 'query_root',
    'blocked_request_author': <Object>[],
    'beacon_by_pk': {
      '__typename': 'beacon',
      'id': _requestId,
      'title': 'Нужна лестница',
      'description': '',
      'needs': '',
      'tags': '',
      'created_at': _createdAt.toIso8601String(),
      'updated_at': _createdAt.toIso8601String(),
      'status': 0,
      'kind': 0,
      'forward_policy': 1,
      'cover_source': 0,
      'is_discoverable': true,
      'viewer_can_forward': true,
      'can_read_content': true,
      'can_read_involvement': true,
      'access_level': BeaconAccessLevel.member.value,
      'access_reasons': BeaconAccessReason.admitted.bit,
      'author': {
        '__typename': 'user',
        'id': _authorId,
        'display_name': _authorName,
        'description': '',
      },
      'admitted_helpers': _admittedHelpers,
      'admitted_helpers_aggregate': _emptyAggregate,
      'help_offers_aggregate': _emptyAggregate,
      'unanswered_help_offers': _emptyAggregate,
      'beacon_images': <Object>[],
      'post_draft_attachments': <Object>[],
      'active_help_offers': <Object>[],
      'participant_help_offers': <Object>[],
    },
  },
  'BeaconAdmittedHelpersRoster': {
    '__typename': 'query_root',
    'beacon_by_pk': {
      '__typename': 'beacon',
      'id': _requestId,
      'admitted_helpers': _admittedHelpers,
    },
  },
};

void main() {
  for (final direction in TextDirection.values) {
    testWidgets(
      '${direction.name}: the help offer author has separate markers',
      (
        tester,
      ) async {
        await tester.pumpWidget(
          _app(
            locale: const Locale('en'),
            child: Directionality(
              textDirection: direction,
              child: HelpOfferTile(
                helpOffer: TimelineHelpOffer(
                  user: _author,
                  message: '',
                  createdAt: _createdAt,
                  updatedAt: _createdAt,
                ),
                beaconId: _requestId,
                beaconAuthor: _author,
                beaconAuthorId: _authorId,
                showAuthorStar: true,
                isOnline: true,
                hasHelpOffer: false,
                peopleTagsEnabled: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        _expectSeparateAuthorMarkers(tester, direction, _authorTile());
      },
    );
  }

  testWidgets(
    'the People tab shows both online author markers on a Russian phone',
    (tester) async {
      const locale = Locale('ru');
      tester.view
        ..physicalSize = kPhoneSurface
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await usePhoneSurface(tester);

      final (view, presence) = (await tester.runAsync(
        () => _loadOnlineAuthor(tester),
      ))!;
      await tester.pumpPeopleTagsWidget(
        _app(
          locale: locale,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<BeaconViewCubit>.value(value: view),
              BlocProvider<PresenceCubit>.value(value: presence),
            ],
            child: BlocBuilder<BeaconViewCubit, BeaconViewState>(
              builder: (_, state) => BeaconPeopleSurface(
                beaconViewCubit: view,
                beaconState: state,
                focusUserId: null,
                peopleTabAttentionActive: false,
                postBuddingEnabled: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final heading = peopleSectionHeader('Помощники');
      expect(peopleSectionCount(tester, heading), 1);
      final context = tester.element(heading);
      expect(Localizations.localeOf(context), locale);
      expect(Directionality.of(context), TextDirection.ltr);
      expect(MediaQuery.sizeOf(context), kPhoneSurface);
      expect(MediaQuery.textScalerOf(context).scale(10), closeTo(13, 0.01));
      final authorRow = find.widgetWithText(TenturaListRow, _authorName);
      expect(authorRow, findsOneWidget);
      expect(tester.takeException(), isNull);
      _expectSeparateAuthorMarkers(tester, TextDirection.ltr, authorRow);
    },
  );
}

Widget _app({required Locale locale, required Widget child}) => MaterialApp(
  theme: TenturaTheme.light(),
  locale: locale,
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: MultiBlocProvider(
    providers: [
      BlocProvider<ProfileCubit>.value(
        value: AuthorSeenProfileCubitStub(_viewer),
      ),
      BlocProvider<ScreenCubit>(create: (_) => ScreenCubit.local()),
    ],
    child: TenturaResponsiveScope(child: Scaffold(body: child)),
  ),
);

Finder _authorTile() => find.byWidgetPredicate(
  (widget) => widget is HelpOfferTile && widget.helpOffer.user.id == _authorId,
);

void _expectSeparateAuthorMarkers(
  WidgetTester tester,
  TextDirection direction,
  Finder tile,
) {
  expect(tile, findsOneWidget);
  Finder inTile(Type type) =>
      find.descendant(of: tile, matching: find.byType(type));
  final face = tester.getRect(inTile(TenturaAvatar));
  final star = tester.getRect(inTile(ProfileAuthorStarBadge));
  final dot = tester.getRect(inTile(TenturaPresenceDot));
  final end = direction == TextDirection.ltr ? 1 : -1;
  expect(
    [star.overlaps(dot), star.center.dy >= face.center.dy],
    [false, false],
    reason: 'The author star and online dot must occupy separate corners.',
  );
  expect((star.center.dx - face.center.dx) * end, greaterThan(0));
  expect(dot.center.dy, greaterThan(face.center.dy));
  expect((dot.center.dx - face.center.dx) * end, greaterThan(0));
}

Future<(BeaconViewCubit, PresenceCubit)> _loadOnlineAuthor(
  WidgetTester tester,
) async {
  final realtime = buildTestRealtimeSync();
  final frames = StreamController<Map<String, dynamic>>();
  final service = UserPresenceService.forTesting(
    messages: frames.stream,
    connectionState: const Stream.empty(),
    send: (_) {},
  );
  final presenceRepository = PresenceRepository(service);
  final presence = PresenceCubit(presenceRepository);
  addTearDown(
    () => tester.runAsync(() async {
      await presence.close();
      await service.dispose();
      await frames.close();
      await realtime.port.dispose();
    }),
  );

  late BeaconViewCubit view;
  final sent = <WireSent>[];
  await withRemoteWire(_requestResponses(), sent, (remote) async {
    final repository = BeaconRepository(remote, realtime.port);
    addTearDown(() => tester.runAsync(repository.dispose));
    view = BeaconViewCubit(
      id: _requestId,
      myProfile: _viewer,
      beaconViewCase: buildTestBeaconViewCase(
        beaconRepo: repository,
        realtimeSyncCase: realtime.case_,
        presenceRepository: presenceRepository,
      ),
      effects: FakeUiEffectPort(),
    );
    addTearDown(() => tester.runAsync(view.close));
    if (!view.state.beaconContextLoaded) {
      await view.stream
          .firstWhere((state) => state.beaconContextLoaded)
          .timeout(_deadline);
    }
    frames.add({
      'type': 'subscription',
      'path': 'user_presence',
      'payload': {
        'intent': 'watch_updates',
        'events': [
          {'user_id': _authorId, 'status': 'online'},
        ],
      },
    });
    if (!presence.isOnline(_authorId)) {
      await presence.stream
          .firstWhere((state) => state[_authorId] == UserPresenceStatus.online)
          .timeout(_deadline);
    }
  }).timeout(_deadline);
  expect(
    sent
        .where((call) => call.operationName == 'BeaconFetchById')
        .map((call) => call.variables['id']),
    contains(_requestId),
  );
  return (view, presence);
}
