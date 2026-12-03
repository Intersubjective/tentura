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
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/graphql_round_trip_server.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'request_open_round_trips_support.dart';

const _requestId = 'B000000000042';
const _title = 'Fix the bike';
const _author = Profile(id: 'U000000000001', displayName: 'Author');
const _bob = Profile(id: 'U000000000002', displayName: 'Bob');
const _avery = Profile(id: 'U000000000003', displayName: 'Avery');
const _anna = Profile(id: 'U000000000004', displayName: 'Anna');
const _offerId = 'PF000000000006';
const _mergeId = 'PM000000000012';

void main() {
  for (final (locale, language) in const [
    (Locale('en'), 'English'),
    (Locale('ru'), 'Russian'),
  ]) {
    testWidgets(
      'A saved offer can be sent from the $language Forwards list',
      (tester) async {
        final russian = locale.languageCode == 'ru';
        if (russian) await usePhoneSurface(tester);
        final l10n = lookupL10n(locale);
        final wire = _SavedOfferWire();
        final forwardNow = russian
            ? find.textContaining(
                RegExp(r'^(Переслать( сейчас)?|Отправить сейчас)$'),
              )
            : find.text('Forward now');
        final waiting = find.textContaining(
          RegExp(
            russian
                ? '^(?:${RegExp.escape(l10n.placeholderForwardPending)}|Ещё не переслан[ао]?|Ожидает(?: пересылки| подтверждения))\$'
                : r'^(?:Pending|Not yet forwarded|Ready to forward|Awaiting confirmation|Offered)$',
            caseSensitive: false,
          ),
        );

        await tester.runAsync(
          () => _openRequest(tester, locale, (page) async {
            await page.settle();
            await page.pumpPeople();
            await page.expandForwards();
            // GraphQL can be idle while the Forwards fold is still opening.
            await tester.pump(kThemeAnimationDuration);
            expect(
              page.cubit.state.forwardsLoaded,
              isTrue,
              reason: page.server.describe(),
            );
            expect(
              wire.trailReads,
              greaterThan(0),
              reason: 'People loaded the GraphQL forward trail',
            );
            expect(tester.takeException(), isNull);
            expect(find.text(_anna.displayName), findsOneWidget);
            expect(waiting, findsOneWidget);
            expect(find.text(l10n.placeholderForwardLapsed), findsNothing);
            expect(find.byType(UnifiedForwardRow), findsNothing);
            expect(wire.confirmations, isEmpty);

            final readsBeforeConfirm = wire.trailReads;
            expect(forwardNow, findsOneWidget);
            await tester.ensureVisible(forwardNow);
            await tester.pump();
            await tester.tap(forwardNow.hitTestable());
            await page.settle();

            expect(wire.confirmations, [
              allOf(
                containsPair('offerId', _offerId),
                containsPair('mergeId', _mergeId),
                containsPair('beaconId', _requestId),
              ),
            ]);
            expect(find.byType(UnifiedForwardRow), findsNothing);
            wire.releaseConfirmationResponse();
            // The forward notification uses the Request's coalesced refresh.
            await page.settle(
              idleFor:
                  BurstCoalescer.window + const Duration(milliseconds: 400),
            );

            expect(wire.trailReads, greaterThan(readsBeforeConfirm));
            expect(forwardNow, findsNothing);
            expect(waiting, findsNothing);
            expect(
              find.descendant(
                of: find.byType(UnifiedForwardRow),
                matching: find.text(_anna.displayName),
              ),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          }, offer: wire),
        );
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );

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
  _SavedOfferWire? offer,
}) async {
  final server = GraphqlRoundTripServer(
    viewerId: _author.id,
    overrides: (type, field, operation) => switch ((type, field)) {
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
        if (offer?.delivered ?? false) _forwardEdge(recipients.length, _anna),
      ],
      ('mutation_root', 'beaconForward')
          when offer != null && operation == _confirmOfferedOperation =>
        {
          '__typename': 'v2_ForwardDeliveryResult',
          'batchId': 'FB000000000001',
          'deliveredRecipientIds': [_anna.id],
          'availabilitySkippedRecipientIds': <String>[],
          'alreadyForwardedRecipientIds': <String>[],
          'blockedSkippedRecipientIds': <String>[],
        },
      ('query_root', 'beaconPendingForwards') when offer != null =>
        offer.readTrail(),
      ('v2_PendingForward', final field) when offer != null =>
        offer.row[field] ?? GraphqlRoundTripServer.auto,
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
    int? confirmationIndex;
    if (offer != null && request.body.contains(_confirmOfferedOperation)) {
      confirmationIndex = offer.recordConfirmation(request.body);
    }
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
    if (confirmationIndex != null) {
      await offer!.receiveConfirmationResponse(response, confirmationIndex);
    }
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
    final wired = buildWiredBeaconViewCase(remote, realtime);
    if (offer != null) {
      GetIt.I.registerSingleton<ForwardCase>(
        buildTestForwardCase(wired.forwards),
      );
    }
    final cubit = BeaconViewCubit(
      id: _requestId,
      myProfile: _author,
      beaconViewCase: wired.viewCase,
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
      offer?.releaseConfirmationResponse();
      await tester.pumpWidget(const SizedBox.shrink());
      server.answerPending();
      await cubit.close();
      await screen.close();
      await profile.close();
      await hierarchy.close();
      if (offer != null) await GetIt.I.unregister<ForwardCase>();
      await wired.forwards.dispose();
      await realtime.port.dispose();
      await remote.close();
      serverClient.close();
    }
  }, () => client);
}

const _confirmOfferedOperation = 'ConfirmOfferedRequestForward';

class _SavedOfferWire {
  final confirmations = <Map<String, Object?>>[];
  final _confirmationResponse = Completer<void>();
  int trailReads = 0;
  bool _delivered = false;

  bool get delivered => _delivered;

  Map<String, Object?> get row => {
    'id': _offerId,
    'beaconId': _requestId,
    'phantomId': 'PH000000000004',
    'senderId': _author.id,
    'displayName': _anna.displayName,
    'state': 'offered',
    'mergeId': _mergeId,
    'recipientId': _anna.id,
  };

  Object readTrail() {
    trailReads++;
    return delivered ? const <Object?>[] : GraphqlRoundTripServer.oneRow;
  }

  int? recordConfirmation(String body) {
    final Object? decoded = jsonDecode(body);
    final operations = decoded is List<Object?> ? decoded : [decoded];
    for (final (index, operation) in operations.indexed) {
      if (operation case {
        'operationName': _confirmOfferedOperation,
        'variables': final Map<String, Object?> variables,
      }) {
        confirmations.add(variables);
        return index;
      }
    }
    return null;
  }

  void releaseConfirmationResponse() {
    if (!_confirmationResponse.isCompleted) _confirmationResponse.complete();
  }

  Future<void> receiveConfirmationResponse(
    http.Response response,
    int index,
  ) async {
    await _confirmationResponse.future;
    if (response.statusCode != 200) return;
    final Object? decoded = jsonDecode(response.body);
    final result = decoded is List<Object?> ? decoded[index] : decoded;
    if (result is! Map<String, Object?>) return;
    if (result['errors'] case final List<Object?> errors
        when errors.isNotEmpty) {
      return;
    }
    final data = result['data'] as Map<String, Object?>?;
    final forward = data?['beaconForward'] as Map<String, Object?>?;
    if (forward?['deliveredRecipientIds'] case final List<Object?> recipients
        when recipients.contains(_anna.id)) {
      _delivered = true;
    }
  }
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

  Future<void> settle({
    VoidCallback? afterFrame,
    Duration idleFor = const Duration(milliseconds: 400),
  }) => server.drain(
    settle: idleFor,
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
                BlocProvider<BeaconViewCubit>.value(value: cubit),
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
