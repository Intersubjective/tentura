@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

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
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_unavailable_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/filled_button_emphasis.dart';
import '../../support/graphql_round_trip_server.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'request_open_round_trips_support.dart';
import 'people_section_finders.dart';
import 'reach_count_expectations.dart';

const _requestId = 'B000000000042';
const _title = 'Fix the bike';
const _author = Profile(id: 'U000000000001', displayName: 'Author');
const _bob = Profile(id: 'U000000000002', displayName: 'Bob');
const _avery = Profile(id: 'U000000000003', displayName: 'Avery');
const _anna = Profile(id: 'U000000000004', displayName: 'Anna');
const _offerId = 'PF000000000006';
const _mergeId = 'PM000000000012';

void main() {
  group('Forward emphasis from wire offers', () {
    for (final (label, offerKind, admitted, tonal) in [
      ('no offer', null, false, false),
      ('unanswered ordinary offer', 0, false, true),
      ('backup offer', TimelineHelpOffer.offerKindBackup, false, false),
      ('accepted ordinary offer', 0, true, false),
    ]) {
      testWidgets('Forward stays in Reach with the right emphasis for $label', (
        tester,
      ) async {
        await tester.runAsync(
          () => _openRequest(
            tester,
            const Locale('en'),
            (page) async {
              await page.pumpNow();
              await page.settle();
              page.expectLoaded();
              final offers = page.cubit.state.helpOffers;
              if (offerKind == null) {
                expect(offers, isEmpty);
              } else {
                expect(offers.single.offerKind, offerKind);
                expect(offers.single.coordinationResponse != null, admitted);
                expect(
                  page.cubit.state.unansweredHelpOffersCount,
                  tonal ? 1 : 0,
                );
              }
              expect(tester.takeException(), isNull);
              final forward = find.text('Forward');
              expect(forward, findsOneWidget);
              final row = find.ancestor(
                of: find.byIcon(Icons.send_outlined),
                matching: find.byType(TenturaListRow),
              );
              final button = find.ancestor(
                of: forward,
                matching: find.byType(FilledButton),
              );
              final buttons = tester.widgetList<FilledButton>(button).toList();
              final reference = tonal
                  ? const FilledButton.tonal(onPressed: null, child: SizedBox())
                  : const FilledButton(onPressed: null, child: SizedBox());
              expect(
                {
                  'inside Reach': find
                      .descendant(of: row, matching: forward)
                      .evaluate()
                      .length,
                  'enabled with the expected emphasis':
                      buttons.length == 1 &&
                      buttons.single.onPressed != null &&
                      filledButtonEmphasis(
                            buttons.single,
                            tester.element(button),
                          ) ==
                          filledButtonEmphasis(
                            reference,
                            tester.element(button),
                          ),
                },
                {'inside Reach': 1, 'enabled with the expected emphasis': true},
              );
            },
            identityWire: (type, field, _) => switch ((type, field)) {
              ('beacon', 'viewer_can_forward') => true,
              ('query_root', 'helpOffersWithCoordination') => [
                if (offerKind != null)
                  {
                    '__typename': 'v2_HelpOfferWithCoordinationRow',
                    'beaconId': _requestId,
                    'userId': _bob.id,
                    'message': 'I can bring the tools.',
                    'status': 0,
                    'createdAt': '2026-10-20T12:00:00Z',
                    'updatedAt': '2026-10-20T12:00:00Z',
                    'roomAccess': admitted ? 3 : 0,
                    'responseType': admitted ? 0 : null,
                    'offerKind': offerKind,
                    'stakeState': 0,
                    'isDirectAuthorForward': false,
                    'user': {
                      '__typename': 'v2_user',
                      'id': _bob.id,
                      'displayName': _bob.displayName,
                      'description': '',
                      'trusts_viewer': false,
                      'is_mutual_friend': false,
                    },
                  },
              ],
              _ => GraphqlRoundTripServer.auto,
            },
          ),
        );
      });
    }
  });

  group('Overview Reach from the forward trail', () {
    for (final (locale, recipients, reachCopy) in [
      (const Locale('en'), <Profile>[], 'Not sent to anyone yet'),
      (const Locale('en'), [_bob, _avery, _anna], 'Forwarded to 3 people'),
      (const Locale('ru'), [_bob, _avery, _anna], 'Отправлено 3 людям'),
    ]) {
      testWidgets('$reachCopy is shown beside the Field status', (
        tester,
      ) async {
        final l10n = lookupL10n(locale);
        await tester.runAsync(
          () => _openRequest(
            tester,
            locale,
            (page) async {
              await page.pumpNow();
              await page.settle();
              page.expectLoaded();
              expect(page.cubit.state.forwardRowCount, recipients.length);
              expect(tester.takeException(), isNull);
              final row = find.ancestor(
                of: find.textContaining(reachCopy, findRichText: true),
                matching: find.byType(TenturaListRow),
              );
              final field = locale.languageCode == 'ru'
                  ? 'Виден в Поле'
                  : 'Live in the Field';
              expect(
                {
                  'Reach copy': row.evaluate().length,
                  'Field status in Reach': find
                      .descendant(of: row, matching: find.text(field))
                      .evaluate()
                      .length,
                  'old hint': find
                      .text(
                        'Live in the Field, sent to nobody yet. Forward it to someone.',
                      )
                      .evaluate()
                      .length,
                  'Forward in Reach': find
                      .descendant(
                        of: row,
                        matching: find.text(l10n.labelForward),
                      )
                      .evaluate()
                      .length,
                  'Forward on Overview': find
                      .text(l10n.labelForward)
                      .evaluate()
                      .length,
                },
                {
                  'Reach copy': 1,
                  'Field status in Reach': 1,
                  'old hint': 0,
                  'Forward in Reach': 1,
                  'Forward on Overview': 1,
                },
              );
            },
            recipients: recipients,
            identityWire: (type, field, _) =>
                (type, field) == ('beacon', 'viewer_can_forward')
                ? true
                : GraphqlRoundTripServer.auto,
          ),
        );
      });
    }
  });

  final nameWireDir = Platform.environment['TENTURA_NAME_WIRE_DIR'];
  testWidgets(
    'Overview names the account that authored the shared Request after a block',
    (tester) async {
      const locale = Locale('en');
      const viewer = Profile(id: 'Uhroomgateobs01', displayName: 'Nora Lane');
      await tester.runAsync(() async {
        final wire = await _readNameWire(nameWireDir!, 'author');
        for (final phase in ['before', 'after']) {
          final response = wire[phase]! as Map<String, Object?>;
          final request = response['beacon_by_pk'] as Map<String, Object?>?;
          final author = request?['author'] as Map<String, Object?>?;
          const name = 'Alina Wade';
          final attributions =
              (response['blocked_request_author']! as List<Object?>)
                  .cast<Map<String, Object?>>();
          await _openRequest(
            tester,
            locale,
            (page) async {
              await page.pumpRequestEntry();
              await page.settle();
              expect(tester.takeException(), isNull);
              expect(
                find.text(
                  phase == 'before'
                      ? name
                      : lookupL10n(locale).beaconViewAuthorLine(name),
                ),
                findsOneWidget,
                reason:
                    'The Request author row should name the account $phase blocking',
              );
              expect(find.textContaining('(not on Tentura yet)'), findsNothing);
              if (phase == 'after') {
                expect(find.byType(BeaconUnavailableBody), findsOneWidget);
                expect(find.byType(BeaconShowcaseSurface), findsNothing);
              }
            },
            viewer: viewer,
            identityWire: (type, field, operation) => switch ((type, field)) {
              ('query_root', 'beacon_by_pk') when request == null => null,
              ('query_root', 'blocked_request_author') => [
                for (final attribution in attributions)
                  {'__typename': 'beacon_forward_edge', ...attribution},
              ],
              ('beacon', 'access_level') => request?['access_level'],
              ('beacon', 'access_reasons') => 8,
              ('user', 'id') => author?['id'],
              ('user', 'display_name') => author?['display_name'],
              _ => GraphqlRoundTripServer.auto,
            },
          );
        }
      });
    },
    skip: nameWireDir == null,
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'Forwards labels a blocked direct recipient with the account name',
    (tester) async {
      const locale = Locale('ru');
      const viewer = Profile(id: 'Uhroomgatefwd01', displayName: 'Ben Cook');
      await usePhoneSurface(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = kPhoneSurface;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        final wire = await _readNameWire(nameWireDir!, 'direct');
        const accountName = 'Rita Shore';
        final accountRow = find.descendant(
          of: find.byType(UnifiedForwardRow),
          matching: find.text(accountName),
        );
        for (final phase in ['before', 'after']) {
          final response = wire[phase]! as Map<String, Object?>;
          List<Map<String, Object?>> edges(String key) =>
              (response[key]! as List<Object?>).cast<Map<String, Object?>>();
          await _openRequest(
            tester,
            locale,
            (page) async {
              await page.settle();
              await page.pumpPeople();
              expect(
                page.cubit.state.forwardsLoaded,
                isTrue,
                reason: page.server.describe(),
              );
              expect(tester.takeException(), isNull);
              expect(
                accountRow,
                findsOneWidget,
                reason: 'The sent row $phase blocking',
              );
              expect(
                find.text(
                  lookupL10n(locale).placeholderForwardName(accountName),
                ),
                findsNothing,
              );
            },
            viewer: viewer,
            identityWire: (type, field, operation) => switch ((type, field)) {
              ('query_root', 'beacon_forward_edge') => [
                for (final edge in edges('beacon_forward_edge'))
                  _namedEdgeFromTransport(edge),
              ],
              ('query_root', 'blocked_sent_edges') => [
                for (final edge in edges('blocked_sent_edges'))
                  _namedEdgeFromTransport(edge),
              ],
              _ => GraphqlRoundTripServer.auto,
            },
          );
        }
      });
    },
    skip: nameWireDir == null,
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'Overview keeps the same forwards line after closing a Request',
    (tester) async {
      const locale = Locale('ru');
      await usePhoneSurface(tester);
      final line = find.text('Отправлено 2 людям');
      final lifecycle = _RequestLifecycleWire();

      await tester.runAsync(() async {
        await _openRequest(
          tester,
          locale,
          (page) async {
            await page.pumpNow();
            await page.settle();
            page.expectLoaded();
            expect(page.cubit.state.beacon.status, BeaconStatus.open);
            expect(line, findsOneWidget, reason: 'Overview before closing');

            final closing = page.cubit.closeBeacon(
              expectedRequiresReviewWindow: false,
            );
            await page.settle();
            final result = await closing.timeout(const Duration(seconds: 5));
            expect(result?.beaconStatus, BeaconStatus.closed);
            expect(page.cubit.state.beacon.status, BeaconStatus.closed);
            expect(tester.takeException(), isNull);
            expect(line, findsOneWidget, reason: 'Overview just after closing');
          },
          pending: true,
          recipients: [_bob],
          lifecycle: lifecycle,
        );

        await _openRequest(
          tester,
          locale,
          (page) async {
            await page.pumpNow();
            await page.settle();
            page.expectLoaded();
            expect(page.cubit.state.beacon.status, BeaconStatus.closed);
            expect(tester.takeException(), isNull);
            expect(line, findsOneWidget, reason: 'Overview on a new visit');
          },
          pending: true,
          recipients: [_bob],
          lifecycle: lifecycle,
        );
      });
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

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
      'Reach never claims no recipients for a pending or failed read in $language',
      (
        tester,
      ) async {
        if (locale.languageCode == 'ru') await usePhoneSurface(tester);
        final l10n = lookupL10n(locale);
        final notSent = find.textContaining(
          locale.languageCode == 'ru'
              ? 'Ещё никому не отправлен'
              : 'Not sent to anyone yet',
          findRichText: true,
        );
        final field = find.textContaining(
          locale.languageCode == 'ru' ? 'Виден в Поле' : 'Live in the Field',
          findRichText: true,
        );
        final oldHint = find.text(
          locale.languageCode == 'ru'
              ? 'Запрос виден в «Поле», но пока никому не отправлен. Перешлите его кому-нибудь.'
              : 'Live in the Field, sent to nobody yet. Forward it to someone.',
        );

        await tester.runAsync(() async {
          // The same live Request can show the hint, but only after a successful
          // read confirms that it has no sends.
          await _openRequest(tester, locale, (page) async {
            await page.pumpNow();
            await page.settle();
            page.expectLoaded();
            expect(oldHint, findsNothing);
            expect(notSent, findsOneWidget);
            expect(field, findsOneWidget);
          });
          await _openRequest(tester, locale, (page) async {
            await page.pumpNow();
            await page.settle();
            page.expectLoaded();
            expect(find.byType(BeaconNowSurface), findsOneWidget);
            expect(page.rejectedForwardRead, isTrue);
            expect(notSent, findsNothing);
            expect(oldHint, findsNothing);
          }, failForwardRead: true);

          await _openRequest(
            tester,
            locale,
            (page) async {
              await page.pumpNow();
              bool showsNoRecipients() =>
                  notSent.evaluate().isNotEmpty ||
                  oldHint.evaluate().isNotEmpty;
              var flashed = showsNoRecipients();
              void sampleHint() => flashed |= showsNoRecipients();
              await page.settle(afterFrame: sampleHint);
              page.releasePendingResponse();
              await page.settle(afterFrame: sampleHint);
              final hintAfterLoad = showsNoRecipients();

              await page.pumpPeople();
              final initialCount = page.forwardsCount;
              final placeholder = find.text(
                l10n.placeholderForwardName(_avery.displayName),
              );
              expect(placeholder, findsOneWidget);
              expect(find.text(l10n.placeholderForwardPending), findsOneWidget);
              expect(find.text(l10n.beaconForwardsEmpty), findsNothing);
              expect(find.byType(UnifiedForwardRow), findsNothing);
              expect(page.forwardsCount, 1);
              expect(tester.takeException(), isNull);

              expect(
                {
                  'no-recipient claim visible during first load': flashed,
                  'no-recipient claim visible after pending send loads':
                      hintAfterLoad,
                  'initial forwards badge': initialCount,
                },
                {
                  'no-recipient claim visible during first load': false,
                  'no-recipient claim visible after pending send loads': false,
                  'initial forwards badge': 1,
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
    'The forward badge matches the initially visible rows before and after the invitee joins',
    (
      tester,
    ) async {
      const locale = Locale('en');
      final l10n = lookupL10n(locale);
      final placeholder = find.text(
        l10n.placeholderForwardName(_avery.displayName),
      );
      final normalRows = find.byType(UnifiedForwardRow);
      final initialBadges = <int?>[];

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
            initialBadges.add(page.forwardsCount);
            expect(placeholder, findsOneWidget);
            expect(find.text(l10n.placeholderForwardPending), findsOneWidget);
            expect(normalRows, findsOneWidget);
            expect(recipient(_bob), findsOneWidget);
            expect(page.forwardsCount, 2);
          },
          pending: true,
          recipients: [_bob],
        );

        // Reopen the Request after signup, using the API's delivered shape.
        await _openRequest(tester, locale, (page) async {
          await page.pumpNow();
          await page.settle();
          expect(find.textContaining('Not sent to anyone yet'), findsNothing);
          expect(
            find.textContaining('Forwarded to 2 people', findRichText: true),
            findsOneWidget,
          );
          expect(
            find.text(
              'Live in the Field, sent to nobody yet. Forward it to someone.',
            ),
            findsNothing,
          );
          await page.pumpPeople();
          initialBadges.add(page.forwardsCount);
          expect(normalRows, findsNWidgets(2));
          expect(recipient(_bob), findsOneWidget);
          expect(recipient(_avery), findsOneWidget);
          expect(placeholder, findsNothing);
          expect(find.text(l10n.placeholderForwardPending), findsNothing);
          expect(page.forwardsCount, 2);
          expect(tester.takeException(), isNull);
        }, recipients: [_bob, _avery]);

        expect(initialBadges, [2, 2]);
      });
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'Reach shows the whole forward count beside Forward on a 375x667 RU phone '
    'at 1.3x text',
    (tester) async {
      const locale = Locale('ru');
      await usePhoneSurface(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = kPhoneSurface;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.runAsync(() async {
        await loadBundledBodyFont();
        await _openRequest(
          tester,
          locale,
          (page) async {
            await page.pumpNow();
            await page.settle();
            page.expectLoaded();
            expect(page.cubit.state.forwardRowCount, 3);
            expect(page.cubit.state.hasUnansweredOrdinaryOffers, isFalse);
            expect(tester.takeException(), isNull);
            expectReachCountUncutBesideForward(
              tester,
              countText: 'Отправлено 3 людям',
              forwardLabel: 'Переслать',
            );
          },
          recipients: [_bob, _avery, _anna],
          identityWire: (type, field, _) =>
              (type, field) == ('beacon', 'viewer_can_forward')
              ? true
              : GraphqlRoundTripServer.auto,
        );
      });
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}

Future<Map<String, Object?>> _readNameWire(
  String directory,
  String kind,
) async =>
    jsonDecode(await File('$directory/$kind.json').readAsString())
        as Map<String, Object?>;

Map<String, Object?> _namedEdgeFromTransport(Map<String, Object?> edge) {
  return {
    ..._forwardEdge(0, _bob),
    ...edge,
    'sender': {
      ..._user(_author),
      ...edge['sender']! as Map<String, Object?>,
    },
    if (edge['recipient'] case final Map<String, Object?> recipient)
      'recipient': {
        ..._user(_bob),
        ...recipient,
      },
  };
}

Future<void> _openRequest(
  WidgetTester tester,
  Locale locale,
  Future<void> Function(_RequestPage) check, {
  Profile viewer = _author,
  GraphqlFieldOverride? identityWire,
  _RequestLifecycleWire? lifecycle,
  bool pending = false,
  bool holdPendingResponse = false,
  List<Profile> recipients = const [],
  bool failForwardRead = false,
  _SavedOfferWire? offer,
}) async {
  final server = GraphqlRoundTripServer(
    viewerId: viewer.id,
    overrides: (type, field, operation) {
      if (identityWire != null) {
        final value = identityWire(type, field, operation);
        if (!identical(value, GraphqlRoundTripServer.auto)) return value;
      }
      return switch ((type, field)) {
        ('beacon', 'id') ||
        ('v2_BeaconDisplayStatus', 'beaconId') => _requestId,
        ('beacon', 'title') => _title,
        ('beacon', 'status') =>
          (lifecycle?.status ?? BeaconStatus.open).smallintValue,
        ('mutation_root', 'beaconClose') when lifecycle != null =>
          lifecycle.close(),
        ('v2_ClosureState', 'status') when lifecycle != null => 1,
        ('beacon', 'access_level') when viewer.id != _author.id => 1,
        ('beacon', 'kind') ||
        ('beacon', 'access_level') ||
        ('beacon', 'forward_policy') => 0,
        ('beacon', 'access_reasons') => viewer.id == _author.id ? 1 : 4,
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
      };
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
    if (failForwardRead && request.body.contains('query ForwardEdgesFetch(')) {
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
    final profile = _ProfileCubit(viewer);
    final hierarchy = _HierarchyCubit();
    final wired = buildWiredBeaconViewCase(remote, realtime);
    if (offer != null) {
      GetIt.I.registerSingleton<ForwardCase>(
        buildTestForwardCase(wired.forwards),
      );
    }
    final cubit = BeaconViewCubit(
      id: _requestId,
      myProfile: viewer,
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

class _RequestLifecycleWire {
  BeaconStatus status = BeaconStatus.open;

  bool close() {
    status = BeaconStatus.closed;
    return true;
  }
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

  Future<void> pumpRequestEntry() => _pump(
    (_) => BeaconShowcaseSurface(
      beaconViewCubit: cubit,
      screenCubit: screen,
    ),
    showUnavailable: true,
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

  Future<void> _pump(
    Widget Function(BeaconViewState) surface, {
    bool showUnavailable = false,
  }) => tester.pumpPeopleTagsWidget(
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
              builder: (_, state) => switch (state.load) {
                BeaconViewUnavailable() when showUnavailable =>
                  BeaconUnavailableBody(
                    load: state.load,
                    onRetry: () {},
                    onGoBack: () {},
                  ),
                _ when state.beaconContentLoaded => surface(state),
                _ => const SizedBox.shrink(),
              },
            ),
          ),
        ),
      ),
    ),
  );

  int? get forwardsCount => peopleSectionCount(
    tester,
    peopleSectionHeader(lookupL10n(locale).labelForwards),
  );
}

class _ProfileCubit extends Cubit<ProfileState> implements ProfileCubit {
  _ProfileCubit(Profile viewer) : super(ProfileState(profile: viewer));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HierarchyCubit extends Cubit<BeaconHierarchyState>
    implements BeaconHierarchyCubit {
  _HierarchyCubit() : super(const BeaconHierarchyState());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
