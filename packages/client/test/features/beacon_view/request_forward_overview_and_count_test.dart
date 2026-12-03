@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/graphql_round_trip_server.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'request_open_round_trips_support.dart';

const _requestId = 'B000000000042';
const _title = 'Fix the bike';
const _author = Profile(id: 'U000000000001', displayName: 'Author');
const _bob = Profile(id: 'U000000000002', displayName: 'Bob');
const _avery = Profile(id: 'U000000000003', displayName: 'Avery');

void main() {
  for (final (locale, language) in const [
    (Locale('en'), 'English'),
    (Locale('ru'), 'Russian'),
  ]) {
    testWidgets(
      'A pending send keeps the Field hint hidden and counts as one forward in $language',
      (
        tester,
      ) async {
        if (locale.languageCode == 'ru') await usePhoneSurface(tester);
        final l10n = lookupL10n(locale);
        final hint = find.text(l10n.beaconLiveSentToNobodyHint);

        await tester.runAsync(() async {
          // The same live Request can show the hint, but only after a successful
          // read confirms that it has no sends.
          await _openRequest(tester, locale, (page) async {
            await page.pumpNow();
            await page.settle();
            page.expectLoaded();
            expect(hint, findsOneWidget);
          });
          await _openRequest(tester, locale, (page) async {
            await page.pumpNow();
            await page.settle();
            page.expectLoaded();
            expect(find.byType(BeaconNowSurface), findsOneWidget);
            expect(page.rejectedForwardRead, isTrue);
            expect(hint, findsNothing);
          }, failForwardRead: true);

          await _openRequest(
            tester,
            locale,
            (page) async {
              await page.pumpNow();
              var flashed = hint.evaluate().isNotEmpty;
              void sampleHint() => flashed |= hint.evaluate().isNotEmpty;
              await page.settle(afterFrame: sampleHint);
              page.releasePendingResponse();
              await page.settle(afterFrame: sampleHint);
              final hintAfterLoad = hint.evaluate().isNotEmpty;

              await page.pumpPeople();
              final beforeExpansion = page.forwardsHeading;
              final placeholder = find.text(
                l10n.placeholderForwardName(_avery.displayName),
              );
              expect(placeholder, findsNothing);
              await page.expandForwards();
              expect(placeholder, findsOneWidget);
              expect(find.text(l10n.placeholderForwardPending), findsOneWidget);
              expect(find.text(l10n.beaconForwardsEmpty), findsNothing);
              expect(find.byType(UnifiedForwardRow), findsNothing);
              expect(page.forwardsHeading, '${l10n.labelForwards} (1)');
              expect(tester.takeException(), isNull);

              expect(
                {
                  'hint visible during the first load': flashed,
                  'hint visible after the Request loads': hintAfterLoad,
                  'collapsed heading': beforeExpansion,
                },
                {
                  'hint visible during the first load': false,
                  'hint visible after the Request loads': false,
                  'collapsed heading': '${l10n.labelForwards} (1)',
                },
              );
            },
            pending: true,
            holdPendingResponse: true,
          );
        });
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }

  testWidgets(
    'The collapsed forward count matches the rows before and after the invitee joins',
    (
      tester,
    ) async {
      const locale = Locale('en');
      final l10n = lookupL10n(locale);
      final placeholder = find.text(
        l10n.placeholderForwardName(_avery.displayName),
      );
      final normalRows = find.byType(UnifiedForwardRow);
      final collapsedHeadings = <String>[];

      Finder recipient(Profile profile) => find.descendant(
        of: normalRows,
        matching: find.text(profile.displayName),
      );

      await tester.runAsync(() async {
        await _openRequest(
          tester,
          locale,
          (page) async {
            await page.pumpNow();
            await page.settle();
            await page.pumpPeople();
            collapsedHeadings.add(page.forwardsHeading);
            expect(placeholder, findsNothing);
            expect(normalRows, findsNothing);

            await page.expandForwards();
            expect(placeholder, findsOneWidget);
            expect(find.text(l10n.placeholderForwardPending), findsOneWidget);
            expect(normalRows, findsOneWidget);
            expect(recipient(_bob), findsOneWidget);
            expect(page.forwardsHeading, 'Forwards (2)');
          },
          pending: true,
          recipients: [_bob],
        );

        // Reopen the Request after signup, using the API's delivered shape.
        await _openRequest(tester, locale, (page) async {
          await page.pumpNow();
          await page.settle();
          expect(find.text(l10n.beaconLiveSentToNobodyHint), findsNothing);
          await page.pumpPeople();
          collapsedHeadings.add(page.forwardsHeading);
          expect(normalRows, findsNothing);

          await page.expandForwards();
          expect(normalRows, findsNWidgets(2));
          expect(recipient(_bob), findsOneWidget);
          expect(recipient(_avery), findsOneWidget);
          expect(placeholder, findsNothing);
          expect(find.text(l10n.placeholderForwardPending), findsNothing);
          expect(page.forwardsHeading, 'Forwards (2)');
          expect(tester.takeException(), isNull);
        }, recipients: [_bob, _avery]);

        expect(collapsedHeadings, ['Forwards (2)', 'Forwards (2)']);
      });
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}

Future<void> _openRequest(
  WidgetTester tester,
  Locale locale,
  Future<void> Function(_RequestPage) check, {
  bool pending = false,
  bool holdPendingResponse = false,
  List<Profile> recipients = const [],
  bool failForwardRead = false,
}) async {
  final server = GraphqlRoundTripServer(
    viewerId: _author.id,
    overrides: (type, field, _) => switch ((type, field)) {
      ('beacon', 'id') || ('v2_BeaconDisplayStatus', 'beaconId') => _requestId,
      ('beacon', 'title') => _title,
      ('beacon', 'status') ||
      ('beacon', 'kind') ||
      ('beacon', 'access_level') ||
      ('beacon', 'forward_policy') => 0,
      ('beacon', 'access_reasons') => 1,
      ('beacon', 'can_read_content') ||
      ('beacon', 'can_read_involvement') ||
      ('beacon', 'can_read_admitted_helpers') ||
      ('beacon', 'is_discoverable') => true,
      ('user', 'id') => _author.id,
      ('user', 'display_name') => _author.displayName,
      ('user', 'image') ||
      ('user', 'user_presence') ||
      ('user', 'user_availability') => null,
      ('query_root', 'beacon_forward_edge') => [
        for (final (index, recipient) in recipients.indexed)
          _forwardEdge(index, recipient),
      ],
      ('query_root', 'beaconPendingForwards') => [
        if (pending)
          {
            '__typename': 'v2_PendingForward',
            'id': 'PF000000000001',
            'beaconId': _requestId,
            'phantomId': 'PH000000000001',
            'senderId': _author.id,
            'displayName': _avery.displayName,
            'state': 'pending',
          },
      ],
      _ => GraphqlRoundTripServer.auto,
    },
  );

  final serverClient = server.client;
  final pendingResponse = Completer<void>();
  if (!holdPendingResponse) pendingResponse.complete();
  var rejectedForwardRead = false;
  final client = MockClient((request) async {
    if (failForwardRead && request.body.contains('beacon_forward_edge(')) {
      rejectedForwardRead = true;
      return http.Response(
        jsonEncode({
          'errors': [
            {'message': 'Forward read unavailable'},
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    final forwarded = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..bodyBytes = request.bodyBytes;
    final response = await http.Response.fromStream(
      await serverClient.send(forwarded),
    );
    if (request.body.contains('beaconPendingForwards(')) {
      await pendingResponse.future;
    }
    return response;
  });

  await http.runWithClient(() async {
    final remote = RemoteApiService(
      const Env(),
      const WebSocketClientRealtimeSocketFactory(),
    );
    await remote.setSessionAuth();
    final realtime = buildTestRealtimeSync();
    final effects = FakeUiEffectPort();
    final screen = ScreenCubit(effects);
    final profile = _ProfileCubit();
    final hierarchy = _HierarchyCubit();
    final cubit = BeaconViewCubit(
      id: _requestId,
      myProfile: _author,
      beaconViewCase: buildWiredBeaconViewCase(remote, realtime).viewCase,
      effects: effects,
    );
    final page = _RequestPage(
      tester: tester,
      locale: locale,
      server: server,
      screen: screen,
      profile: profile,
      hierarchy: hierarchy,
      cubit: cubit,
      rejected: () => rejectedForwardRead,
      pendingResponse: pendingResponse,
    );
    try {
      await check(page);
    } finally {
      page.releasePendingResponse();
      await tester.pumpWidget(const SizedBox.shrink());
      server.answerPending();
      await cubit.close();
      await screen.close();
      await profile.close();
      await hierarchy.close();
      await realtime.port.dispose();
      await remote.close();
      serverClient.close();
    }
  }, () => client);
}

Map<String, Object?> _forwardEdge(int index, Profile recipient) => {
  '__typename': 'beacon_forward_edge',
  'id': 'F00000000000$index',
  'beacon_id': _requestId,
  'created_at': '2026-10-20T12:00:00Z',
  'note': '',
  'recipient_rejected': false,
  'recipient_rejection_message': '',
  'sender': _user(_author),
  'recipient': _user(recipient),
};

Map<String, Object?> _user(Profile profile) => {
  '__typename': 'user',
  'id': profile.id,
  'display_name': profile.displayName,
  'description': '',
};

class _RequestPage {
  _RequestPage({
    required this.tester,
    required this.locale,
    required this.server,
    required this.screen,
    required this.profile,
    required this.hierarchy,
    required this.cubit,
    required this.rejected,
    required this.pendingResponse,
  });

  final WidgetTester tester;
  final Locale locale;
  final GraphqlRoundTripServer server;
  final ScreenCubit screen;
  final _ProfileCubit profile;
  final _HierarchyCubit hierarchy;
  final BeaconViewCubit cubit;
  final bool Function() rejected;
  final Completer<void> pendingResponse;

  bool get rejectedForwardRead => rejected();

  void releasePendingResponse() {
    if (!pendingResponse.isCompleted) pendingResponse.complete();
  }

  Future<void> settle({VoidCallback? afterFrame}) => server.drain(
    wait: () async {
      const frame = Duration(milliseconds: 10);
      await Future<void>.delayed(frame);
      await tester.pump(frame);
      afterFrame?.call();
    },
  );

  Future<void> pumpNow() => _pump(
    (state) => BeaconNowSurface(
      beaconViewCubit: cubit,
      screenCubit: screen,
      beaconState: state,
      onSurfaceSelected: (_) {},
      onActivatePeopleTabAttention: () {},
      onFocusCoordinationItem: (_) {},
      onOpenGeneralThread: () {},
    ),
  );

  void expectLoaded() {
    expect(cubit.state.firstLoadDone, isTrue, reason: server.describe());
    expect(cubit.state.loadError, isNull, reason: server.describe());
    expect(cubit.state.beacon.title, _title);
  }

  Future<void> pumpPeople() async {
    expectLoaded();
    await _pump(
      (state) => BeaconPeopleSurface(
        beaconViewCubit: cubit,
        beaconState: state,
        focusUserId: null,
        peopleTabAttentionActive: false,
        postBuddingEnabled: false,
      ),
    );
    await settle();
  }

  Future<void> _pump(Widget Function(BeaconViewState) surface) =>
      tester.pumpPeopleTagsWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: locale,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ScreenCubit>.value(value: screen),
                BlocProvider<ProfileCubit>.value(value: profile),
                BlocProvider<BeaconHierarchyCubit>.value(value: hierarchy),
              ],
              child: Scaffold(
                body: BlocBuilder<BeaconViewCubit, BeaconViewState>(
                  bloc: cubit,
                  builder: (_, state) => state.beaconContentLoaded
                      ? surface(state)
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      );

  Finder get _heading => find.textContaining(
    RegExp(
      '^${RegExp.escape(lookupL10n(locale).labelForwards)}(?: \\(\\d+\\))?\$',
    ),
  );

  String get forwardsHeading => tester.widget<Text>(_heading).data!;

  Future<void> expandForwards() async {
    expect(_heading, findsOneWidget);
    await tester.ensureVisible(_heading);
    await tester.tap(_heading);
    await settle();
  }
}

class _ProfileCubit extends Cubit<ProfileState> implements ProfileCubit {
  _ProfileCubit() : super(const ProfileState(profile: _author));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HierarchyCubit extends Cubit<BeaconHierarchyState>
    implements BeaconHierarchyCubit {
  _HierarchyCubit() : super(const BeaconHierarchyState());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
