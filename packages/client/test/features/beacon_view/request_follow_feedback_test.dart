import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/burst_coalescer.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/ui/message/inbox_messages.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/graphql_round_trip_server.dart';
import '../../support/phone_surface.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import 'beacon_view_screen_harness.dart';
import 'request_open_round_trips_support.dart';

const _recipient = Profile(id: 'Ufollowrecipient', displayName: 'Ольга');
const _beaconId = kOpenRoundsBeaconId;
const _inboxSetStatus = 'InboxSetStatus';
const _guidanceKey = 'actionWatchExplanation';
const _title = 'Принести лестницу';
final _overflow = find.byKey(TestIds.key(TestIds.beaconOverflowMenu));
Future<void> _openMenu(WidgetTester tester) async {
  expect(_overflow, findsOneWidget);
  await tester.tap(_overflow);
  await tester.pumpAndSettle();
}

void _expectFullPhoneText(WidgetTester tester, Finder text) {
  expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse);
  final bounds = tester.getRect(text);
  expect(bounds.intersect(Offset.zero & kPhoneSurface), bounds);
}

Finder _audience(L10n l10n) {
  final (forwarder, sees) = l10n.localeName == 'ru'
      ? (r'отправ|пересл', 'увид')
      : ('forward', r'\bwill see\b');
  return find.textContaining(
    RegExp(
      '(?=[^\\n]*(?:$forwarder))(?=[^\\n]*$sees)'
      '(?=[^\\n]*${RegExp.escape(l10n.forwardReactionWatching)})[^\\n]+',
      caseSensitive: false,
    ),
    findRichText: true,
  );
}

typedef _ScreenCheck = Future<void> Function(L10n l10n);

Future<void> _withRequest(
  WidgetTester tester,
  String language,
  _FollowWire wire,
  _ScreenCheck check,
) async {
  await tester.runAsync(loadBundledBodyFont);
  await http.runWithClient(() async {
    final remote = RemoteApiService(
      const Env(),
      const WebSocketClientRealtimeSocketFactory(),
    );
    final realtime = buildTestRealtimeSync();
    final effects = UiEffectBus();
    await remote.setSessionAuth();
    final wired = buildWiredBeaconViewCase(remote, realtime);
    final cubit = BeaconViewCubit(
      id: wire.beaconId,
      myProfile: wire.viewer,
      beaconViewCase: wired.viewCase,
      effects: effects,
    );
    final host = beaconViewHarnessHost(beaconId: wire.beaconId);
    try {
      await wire.settle(tester);
      await pumpBeaconViewHarness(
        tester,
        size: kPhoneSurface,
        locale: Locale(language),
        beaconState: cubit.state,
        beaconViewCubit: cubit,
        threadsState: beaconViewHarnessThreadsState(),
        host: host,
        uiEffects: effects,
        appBuilder: (_, child) =>
            UiEffectHandler(effects: effects, child: child!),
      );
      await wire.settle(tester);
      expect(
        cubit.state.beaconContextLoaded,
        isTrue,
        reason: '${cubit.state.loadError}\n${wire.server.describe()}',
      );
      expect(cubit.state.isBeaconMine, wire.isAuthor);
      expect(cubit.state.isHelpOffered, wire.hasOfferedHelp);
      expect(cubit.state.inboxStatus?.index, wire.initialStatus);
      expect(find.text(_title), findsWidgets);
      final context = tester.element(_overflow);
      expect(MediaQuery.sizeOf(context), const Size(375, 667));
      final l10n = L10n.of(context)!;
      expect(l10n.localeName, language);
      await check(l10n);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      wire.server.answerPending();
      final closeHost = host.close();
      await tester.pump();
      await closeHost;
      await tester.runAsync(() async {
        await cubit.close();
        await wired.forwards.dispose();
        await wired.beacons.dispose();
        await realtime.port.dispose();
        await remote.close();
        await unregisterBeaconViewHarnessGetIt();
      });
    }
  }, () => wire.client);
}

Future<void> _followFromMenu(
  WidgetTester tester,
  L10n l10n,
  _FollowWire wire,
) async {
  await _openMenu(tester);
  await tester.tap(find.text(l10n.actionWatch));
  await wire.settle(tester);
  await tester.pumpAndSettle();
  expect(
    wire.writes,
    [(wire.beaconId, 1)],
    reason: 'Follow must persist Watching via $_inboxSetStatus.',
  );
}

String? _guidanceCopy(String language) {
  // Read the catalog before its new getter exists so this test can go red
  // without a compile error. The menu must render the catalog value.
  final catalog =
      jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
          as Map<String, dynamic>;
  return catalog[_guidanceKey] as String?;
}

void main() {
  setUp(() {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  });

  for (final language in ['en', 'ru']) {
    testWidgets(
      'only a recipient waiting to act sees Follow and its explanation ($language, 375×667)',
      (tester) async {
        final guidance = _guidanceCopy(language);
        for (final (label, wire, canFollow, canReturn) in [
          ('already following', _FollowWire(initialStatus: 1), false, true),
          (
            'author',
            _FollowWire(isAuthor: true, initialStatus: null),
            false,
            false,
          ),
          ('offered help', _FollowWire(hasOfferedHelp: true), false, false),
          ('not in inbox', _FollowWire(initialStatus: null), false, false),
          ('waiting on recipient', _FollowWire(), true, false),
        ]) {
          await _withRequest(tester, language, wire, (l10n) async {
            await _openMenu(tester);
            final follow = find.text(l10n.actionWatch);
            expect(
              follow,
              canFollow ? findsOneWidget : findsNothing,
              reason: '$label: Follow action',
            );
            expect(
              find.text(l10n.actionStopWatching),
              canReturn ? findsOneWidget : findsNothing,
              reason: '$label: Return to Waiting on you action',
            );
            if (!canFollow) {
              if (guidance != null && guidance.isNotEmpty) {
                expect(
                  find.text(guidance, findRichText: true),
                  findsNothing,
                  reason: '$label: no Follow subtitle',
                );
                expect(
                  find.byTooltip(guidance),
                  findsNothing,
                  reason: '$label: no Follow tooltip',
                );
              }
            } else {
              expect(
                guidance,
                allOf(isNotNull, isNotEmpty),
                reason:
                    'The Follow explanation needs localized $_guidanceKey copy ($language).',
              );
              if (language == 'en') {
                expect(
                  guidance,
                  matches(r'^Keep up with updates without offering help\.?$'),
                );
              } else {
                expect(
                  guidance,
                  matches(RegExp('[А-Яа-яЁё]')),
                  reason: 'The Russian explanation is not an English fallback.',
                );
              }
              final subtitle = find.text(guidance!, findRichText: true);
              final tooltip = find.byTooltip(guidance);
              final row = find.ancestor(
                of: follow,
                matching: find.byType(PopupMenuItem<String>),
              );
              final rowSubtitle = find.descendant(of: row, matching: subtitle);
              if (rowSubtitle.evaluate().isNotEmpty) {
                expect(rowSubtitle, findsOneWidget);
                _expectFullPhoneText(tester, rowSubtitle);
              } else {
                expect(
                  find.descendant(of: row, matching: tooltip),
                  findsOneWidget,
                  reason:
                      'Follow explains what it does in a localized subtitle or tooltip: $guidance',
                );
              }
            }
          });
        }
      },
    );

    testWidgets(
      'following confirms the move and Undo restores the Request ($language, 375×667)',
      (tester) async {
        final wire = _FollowWire();
        await _withRequest(tester, language, wire, (l10n) async {
          await _followFromMenu(tester, l10n, wire);
          final movedCopy = InboxBeaconMovedMessage(
            beaconId: wire.beaconId,
            toStatus: InboxItemStatus.watching,
          ).toL10n(l10n.localeName);
          final snack = find.byType(SnackBar);
          final message = find.descendant(
            of: snack,
            matching: find.text(movedCopy),
          );
          final undo = find.descendant(
            of: snack,
            matching: find.text(l10n.peopleTagsUndo),
          );
          expect(
            message,
            findsOneWidget,
            reason: 'Follow confirms the move in a localized snackbar.',
          );
          expect(
            undo.hitTestable(),
            findsOneWidget,
            reason: 'The confirmation offers a reachable localized Undo.',
          );
          _expectFullPhoneText(tester, message);
          await tester.tap(undo);
          await wire.settle(tester);
          await tester.pumpAndSettle();
          expect(
            wire.writes,
            [(wire.beaconId, 1), (wire.beaconId, 0)],
            reason: 'Undo must persist Waiting on you via $_inboxSetStatus.',
          );

          await _openMenu(tester);
          expect(find.text(l10n.actionWatch), findsOneWidget);
          expect(find.text(l10n.actionStopWatching), findsNothing);
        });
      },
    );

    testWidgets(
      'the first Follow discloses who sees Following and can be dismissed ($language, 375×667)',
      (tester) async {
        final wire = _FollowWire();
        await _withRequest(tester, language, wire, (l10n) async {
          final audience = _audience(l10n);
          expect(audience, findsNothing);
          await _followFromMenu(tester, l10n, wire);
          expect(
            audience,
            findsOneWidget,
            reason:
                'The first Follow tells the recipient who will see “${l10n.forwardReactionWatching}”.',
          );
          _expectFullPhoneText(tester, audience);
          final dismissLabel = l10n.beaconViewBannerDismiss;
          final textAction = find.text(dismissLabel).hitTestable();
          final dismiss = textAction.evaluate().isNotEmpty
              ? textAction
              : find.byTooltip(dismissLabel).hitTestable();
          expect(
            dismiss,
            findsOneWidget,
            reason: 'Reachable $dismissLabel control',
          );
          await tester.tap(dismiss);
          await tester.pumpAndSettle();
          expect(
            audience,
            findsNothing,
            reason: 'Dismiss closes the disclosure.',
          );
        });

        // The next Request has a fresh cubit and screen but the same account
        // and preferences; widget-local dismissal would not survive this.
        final next = _FollowWire(beaconId: 'BfollowNext1');
        await _withRequest(tester, language, next, (l10n) async {
          await _followFromMenu(tester, l10n, next);
          expect(
            _audience(l10n),
            findsNothing,
            reason: 'The dismissed disclosure stays hidden on another Request.',
          );
        });
      },
    );
  }

  for (final (newer, shown) in [
    (null, InboxItemStatus.needsMe),
    (1, InboxItemStatus.watching),
  ]) {
    testWidgets(
      'returning a dismissed Request from its screen '
      '${newer == null ? 'withdraws the dismissal' : 'keeps a newer decision'}',
      (tester) async {
        final wire = _FollowWire(initialStatus: 2);
        await _withRequest(tester, 'en', wire, (l10n) async {
          // Another session decides anew while this screen is open.
          if (newer != null) wire.decideElsewhere(newer);
          await _openMenu(tester);
          await tester.tap(find.text(l10n.actionMoveToInbox));
          await wire.settle(tester);
          // The refresh waits for a burst of hints to end.
          await tester.pump(BurstCoalescer.window);
          await wire.settle(tester);
          await tester.pumpAndSettle();

          expect(wire.returns, [wire.beaconId]);
          expect(
            wire.writes,
            isEmpty,
            reason: 'A bare status write leaves the contact marks behind.',
          );
          final cubit = tester.element(_overflow).read<BeaconViewCubit>();
          expect(cubit.state.inboxStatus, shown);
        });
      },
    );
  }
}

/// The HTTP peer holds the recipient's Inbox row; the app must read and write
/// it through the real repository and Ferry link chain.
class _FollowWire {
  _FollowWire({
    this.beaconId = _beaconId,
    this.initialStatus = 0,
    this.isAuthor = false,
    this.hasOfferedHelp = false,
  });

  final String beaconId;
  final int? initialStatus;
  final bool isAuthor;
  final bool hasOfferedHelp;
  Profile get viewer => isAuthor
      ? const Profile(id: kOpenRoundsAuthorId, displayName: 'Анна')
      : _recipient;
  final writes = <(String, int)>[];

  /// The Requests returned from the dismissed ones through the guarded call.
  final returns = <String>[];
  var _returned = false;

  void decideElsewhere(int status) => _inboxStatus = status;

  late var _inboxStatus = initialStatus;

  late final server = GraphqlRoundTripServer(
    viewerId: viewer.id,
    overrides: (type, field, operation) => switch ((type, field)) {
      ('beacon', 'id') => beaconId,
      ('beacon', 'title') => _title,
      ('beacon', 'status' || 'kind' || 'forward_policy') => 0,
      (
        'beacon',
        'can_read_content' || 'can_read_involvement' || 'is_discoverable',
      ) =>
        true,
      ('beacon', 'access_level') =>
        (isAuthor ? BeaconAccessLevel.author : BeaconAccessLevel.observer)
            .value,
      ('beacon', 'access_reasons') =>
        (isAuthor ? BeaconAccessReason.author : BeaconAccessReason.forwarded)
            .bit,
      ('user', 'id') => kOpenRoundsAuthorId,
      ('user', 'display_name') => 'Анна',
      ('query_root', 'myHelpOffer') when !hasOfferedHelp => null,
      ('query_root', 'helpOffersWithCoordination') =>
        hasOfferedHelp ? GraphqlRoundTripServer.oneRow : const [],
      ('v2_HelpOfferWithCoordinationRow', 'beaconId') => beaconId,
      ('v2_HelpOfferWithCoordinationRow', 'userId') => viewer.id,
      ('v2_HelpOfferWithCoordinationRow', 'status') => 0,
      ('v2_user', 'id')
          when operation == 'MyHelpOffer' ||
              operation == 'HelpOffersWithCoordination' =>
        viewer.id,
      ('query_root', 'inbox_item') =>
        _inboxStatus == null ? const [] : GraphqlRoundTripServer.oneRow,
      ('inbox_item', 'status') => _inboxStatus,
      ('inbox_item', 'inbox_provenance_data') => jsonEncode({
        'senders': [
          {'id': kOpenRoundsAuthorId, 'displayName': 'Анна'},
        ],
        'totalDistinctSenders': 1,
      }),
      ('inbox_item', 'latest_note_preview') => '',
      ('inbox_item_mutation_response', 'affected_rows') => 1,
      ('v2_ForwardRemoval', 'applied') => _returned,
      _ => GraphqlRoundTripServer.auto,
    },
  );

  late final _serverClient = server.client;

  late final http.Client client = MockClient((request) async {
    if (!request.url.path.endsWith('/session/access-token')) {
      final body = jsonDecode(request.body);
      for (final operation in body is List ? body : [body]) {
        final op = operation as Map<String, dynamic>;
        final variables = op['variables'] as Map<String, dynamic>? ?? const {};
        if (op['operationName'] == 'ForwardRemovalReturn') {
          returns.add(variables['beaconId'] as String);
          _returned = _inboxStatus == 2;
          if (_returned) _inboxStatus = 0;
        }
        if (op['operationName'] != _inboxSetStatus) continue;
        final id = variables['beaconId'] as String;
        final status = variables['status'] as int;
        writes.add((id, status));
        if (id == beaconId) _inboxStatus = status;
      }
    }
    final forwarded = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..bodyBytes = request.bodyBytes;
    return http.Response.fromStream(await _serverClient.send(forwarded));
  });

  Future<void> settle(WidgetTester tester) => server.drain(
    wait: () => tester.pump(const Duration(milliseconds: 10)),
  );
}
