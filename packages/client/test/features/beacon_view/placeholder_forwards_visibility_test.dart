@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/graphql_round_trip_server.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/person_row_semantics.dart';
import '../../support/phone_surface.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../invitation/reopen_used_request_invite_test.dart'
    show expectClosedRequestFromCopiedInvite;
import 'request_open_round_trips_support.dart';
import 'people_section_finders.dart';

const _requestId = 'B000000000042';
const _sender = Profile(id: 'U000000000001', displayName: 'Sender');
const _author = Profile(id: 'U000000000002', displayName: 'Author');
const _member = Profile(id: 'U000000000003', displayName: 'Member');

const _offerId = 'PF000000000003';
const _mergeId = 'PM000000000003';
const _otherSenderForwards = [
  ('PF000000000004', 'PH000000000004', 'Нина', 'pending'),
  ('PF000000000005', 'PH000000000005', 'Вера', 'lapsed'),
];

void main() {
  testWidgets('a link copied from Forwards opens the closed Request', (
    tester,
  ) async {
    const locale = Locale('ru');
    const code = 'I806d29daebbe';
    final l10n = lookupL10n(locale);
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await usePhoneSurface(tester);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = kPhoneSurface;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _openForwards(
        tester,
        locale,
        _author,
        (settle) async {
          final row = find.text(l10n.placeholderForwardName('Аня'));
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          tapPersonRowButton('Аня');
          await settle();
          await tester.pumpAndSettle();
          expect(find.byType(PhantomContextPanel), findsOneWidget);
          final action = find.text(l10n.personCreateCopyInvite);
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          await tester.tap(action.hitTestable());
          await settle();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
        withPersonPanels: true,
        copyInviteCode: code,
      );
    });
    expect(copied, [
      Uri.parse(kServerName).resolve('/invite/$code').toString(),
    ]);
    await expectClosedRequestFromCopiedInvite(tester, Uri.parse(copied.single));
  }, timeout: const Timeout(Duration(seconds: 45)));

  group('Forwards person panels', () {
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    for (final (name, status, offered) in [
      ('Аня', l10n.placeholderForwardPending, false),
      ('Вася', l10n.placeholderForwardLapsed, false),
      ('Даша', l10n.placeholderForwardOffered, true),
    ]) {
      for (final keyboard in [false, true]) {
        final method = keyboard ? 'Enter' : 'tap';
        testWidgets('$status opens the sender’s person panel with $method', (
          tester,
        ) async {
          await usePhoneSurface(tester);
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = kPhoneSurface;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          await tester.runAsync(() async {
            if (offered) {
              await _expectForwardNowIsIndependent(tester, locale);
            }
            await _openForwards(
              tester,
              locale,
              _author,
              (_) async {
                final row = find.text(
                  offered ? name : l10n.placeholderForwardName(name),
                );
                expect(row, findsOneWidget);
                final rowContent = find
                    .ancestor(of: row, matching: find.byType(Column))
                    .first;
                expect(
                  find.descendant(of: rowContent, matching: find.text(status)),
                  findsOneWidget,
                );
                await tester.ensureVisible(row);
                await tester.pumpAndSettle();
                expect(row.hitTestable(), findsOneWidget);
                final context = tester.element(row);
                expect(MediaQuery.sizeOf(context), const Size(375, 667));
                expect(Localizations.localeOf(context), locale);
                expect(tester.takeException(), isNull);
                for (final (_, _, otherName, _) in _otherSenderForwards) {
                  final otherLabel = find.text(
                    l10n.placeholderForwardName(otherName),
                  );
                  expect(otherLabel, findsOneWidget);
                  expect(
                    find.ancestor(
                      of: otherLabel,
                      matching: find.byType(InkWell),
                    ),
                    findsNothing,
                  );
                }

                if (keyboard) await tabToPersonRow(tester, name);
                personRowButton(name);
                final panel = find.byType(PhantomContextPanel);
                expect(panel, findsNothing);

                void expectOpenPanel() {
                  expect(tester.takeException(), isNull);
                  expect(panel, findsOneWidget);
                  expect(
                    find.descendant(of: panel, matching: find.text(name)),
                    findsWidgets,
                  );
                }

                if (keyboard) {
                  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
                } else {
                  tapPersonRowButton(name);
                }
                await tester.pumpAndSettle();
                expectOpenPanel();

                if (!keyboard) {
                  await tester.tap(
                    find.descendant(
                      of: panel,
                      matching: find.byTooltip(l10n.buttonClose),
                    ),
                  );
                  await tester.pumpAndSettle();
                  expect(panel, findsNothing);
                  await tester.ensureVisible(row);
                  await tester.pumpAndSettle();
                  expect(row.hitTestable(), findsOneWidget);
                  await tester.tap(row);
                  await tester.pumpAndSettle();
                  expectOpenPanel();
                }
              },
              withPersonPanels: true,
            );
          });
        }, timeout: const Timeout(Duration(seconds: 30)));
      }
    }
  });

  final nameWireDir = Platform.environment['TENTURA_NAME_WIRE_DIR'];
  testWidgets(
    'Forwards labels a blocked linked recipient with the account name',
    (tester) async {
      const locale = Locale('ru');
      await usePhoneSurface(tester);
      await tester.runAsync(() async {
        final capture =
            jsonDecode(
                  await File('$nameWireDir/linked.json').readAsString(),
                )
                as Map<String, Object?>;
        final author = Profile(
          id: capture['authorId']! as String,
          displayName: _author.displayName,
        );
        await _openForwards(
          tester,
          locale,
          author,
          (_) {
            final copy = lookupL10n(locale);
            expect(find.text(copy.placeholderForwardLapsed), findsOneWidget);
            expect(find.text('Avery Chen'), findsOneWidget);
            expect(find.textContaining('Avery from gardening'), findsNothing);
            expect(
              find.text(copy.placeholderForwardName('Avery Chen')),
              findsNothing,
            );
          },
          requestId: capture['requestId']! as String,
          forwardResponse: capture['body']! as String,
        );
      });
    },
    skip: nameWireDir == null,
  );

  final wirePath = Platform.environment['TENTURA_BLOCKED_FORWARD_WIRE'];
  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      'the author sees distinct placeholder statuses from the server in ${locale.languageCode}',
      (tester) async {
        if (locale.languageCode == 'ru') await usePhoneSurface(tester);
        await tester.runAsync(() async {
          final capture =
              jsonDecode(await File(wirePath!).readAsString())
                  as Map<String, Object?>;
          final author = Profile(
            id: capture['authorId']! as String,
            displayName: _author.displayName,
          );
          await _openForwards(
            tester,
            locale,
            author,
            (_) {
              _expectPlaceholderStatuses(tester, locale, lapsedName: 'Avery');
            },
            requestId: capture['requestId']! as String,
            forwardResponse: capture['body']! as String,
          );
        });
      },
      skip: wirePath == null,
      timeout: const Timeout(Duration(seconds: 30)),
    );

    testWidgets(
      'the author sees the lapsed and pending placeholder rows in ${locale.languageCode}',
      (tester) async {
        final russian = locale.languageCode == 'ru';
        if (russian) await usePhoneSurface(tester);
        await tester.runAsync(() async {
          await _openForwards(tester, locale, _author, (_) {
            _expectPlaceholderStatuses(tester, locale, lapsedName: 'Vasya');
          }, authorOwnsForwards: true);
        });
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );

    testWidgets(
      'the admitted sender sees the count and initially open private placeholder forwards in ${locale.languageCode}',
      (tester) async {
        if (locale.languageCode == 'ru') await usePhoneSurface(tester);
        await tester.runAsync(() async {
          final row = _rowName(locale);
          // A mixed response still hides these rows from an unrelated member.
          await _openForwards(tester, locale, _member, (_) {
            expect(row, findsNothing);
            expect(_status(locale, lapsed: false), findsNothing);
            expect(_status(locale, lapsed: true), findsNothing);
          });
          await _openForwards(tester, locale, _sender, (_) {
            expect(row, findsNWidgets(2));
            final pending = _status(locale, lapsed: false);
            final lapsed = _status(locale, lapsed: true);
            expect(pending, findsOneWidget);
            expect(lapsed, findsOneWidget);

            _expectBilingual(
              tester,
              locale,
              row.first,
              _suffixPattern('en'),
              _suffixPattern('ru'),
              onTemplate: (template) => template.replaceAll(
                RegExp(r'\{\w+\}'),
                'Vasya',
              ),
            );
            for (final (finder, expired) in [
              (pending, false),
              (lapsed, true),
            ]) {
              _expectBilingual(
                tester,
                locale,
                finder,
                _statusPattern('en', lapsed: expired),
                _statusPattern('ru', lapsed: expired),
              );
            }
            expect(tester.takeException(), isNull);
          });
        });
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  }
}

Future<void> _expectForwardNowIsIndependent(
  WidgetTester tester,
  Locale locale,
) async {
  final confirmations = <Object?>[];
  await _openForwards(
    tester,
    locale,
    _author,
    (_) async {
      final forwardNow = find.text(lookupL10n(locale).linkedPersonForwardNow);
      await tester.ensureVisible(forwardNow);
      await tester.pumpAndSettle();
      expect(forwardNow.hitTestable(), findsOneWidget);
      await tester.tap(forwardNow);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(PhantomContextPanel), findsNothing);
      expect(confirmations, [
        {
          'beaconId': _requestId,
          'recipientIds': <Object?>[],
          'offerId': _offerId,
          'mergeId': _mergeId,
        },
      ]);
    },
    withPersonPanels: true,
    confirmations: confirmations,
  );
}

void _expectPlaceholderStatuses(
  WidgetTester tester,
  Locale locale, {
  required String lapsedName,
}) {
  final russian = locale.languageCode == 'ru';
  final suffix = russian ? 'ещё не в Тентуре' : 'not on Tentura yet';
  final pending = russian ? 'В ожидании' : 'Pending';
  final lapsed = russian ? 'Устарела' : 'Lapsed';
  for (final (name, status, otherStatus) in [
    (lapsedName, lapsed, pending),
    ('Anya', pending, lapsed),
  ]) {
    final label = find.text('$name ($suffix)');
    expect(label, findsOneWidget);
    final row = tester.element(label).findAncestorWidgetOfExactType<Column>();
    expect(row, isNotNull);
    final contents = find.byWidgetPredicate((widget) => identical(widget, row));
    expect(
      find.descendant(of: contents, matching: find.text(status)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: contents, matching: find.text(otherStatus)),
      findsNothing,
    );
  }
  expect(tester.takeException(), isNull);
}

RegExp _suffixPattern(String language) => RegExp(
  language == 'ru'
      ? r'^(?:Vasya )?\(?(?:ещ[её] не в (?:Тентуре|Tentura)|ещ[её] нет в (?:Тентуре|Tentura))\)?$'
      : r'^(?:Vasya )?\(?not on Tentura yet\)?$',
  caseSensitive: false,
);

Finder _rowName(Locale locale) => find.textContaining(
  RegExp(
    locale.languageCode == 'ru'
        ? r'^Vasya \((?:ещ[её] не в|ещ[её] нет в) (?:Тентуре|Tentura)\)$'
        : r'^Vasya \(not on Tentura yet\)$',
    caseSensitive: false,
  ),
  findRichText: true,
);

RegExp _statusPattern(String language, {required bool lapsed}) => RegExp(
  switch ((language, lapsed)) {
    ('ru', false) =>
      r'^(?:ожидает(?: регистрации| вступления)?|в ожидании|ожидание)$',
    ('ru', true) =>
      r'^(?:ист[её]к(?:ла|ло)?|просрочен[ао]?|устарел[ао]?|недействителен|потерял[ао]? актуальность)$',
    (_, false) => r'^(?:pending|awaiting (?:signup|registration|joining))$',
    (_, true) => r'^(?:lapsed|expired|no longer valid)$',
  },
  caseSensitive: false,
);

Finder _status(Locale locale, {required bool lapsed}) => find.textContaining(
  _statusPattern(locale.languageCode, lapsed: lapsed),
  findRichText: true,
);

void _expectBilingual(
  WidgetTester tester,
  Locale locale,
  Finder finder,
  RegExp english,
  RegExp russian, {
  String Function(String)? onTemplate,
}) {
  final text = switch (tester.widget(finder)) {
    Text(:final data, :final textSpan) => data ?? textSpan!.toPlainText(),
    RichText(:final text) => text.toPlainText(),
    final widget => throw StateError('Unexpected label: $widget'),
  };
  final en = _readArb('en');
  final ru = _readArb('ru');
  final forbidden = RegExp('phantom|фантом|beacon|маяк', caseSensitive: false);
  expect(
    en.keys.any((key) {
      final a = en[key];
      final b = ru[key];
      if (a is! String || b is! String) return false;
      final enText = onTemplate?.call(a) ?? a;
      final ruText = onTemplate?.call(b) ?? b;
      final rendered = locale.languageCode == 'ru' ? ruText : enText;
      final variants = {
        rendered,
        if (onTemplate != null) ...{
          'Vasya $rendered',
          'Vasya ($rendered)',
          'Vasya (${rendered.toLowerCase()})',
        },
      };
      return english.hasMatch(enText) &&
          russian.hasMatch(ruText) &&
          !forbidden.hasMatch(enText) &&
          !forbidden.hasMatch(ruText) &&
          variants.contains(text);
    }),
    isTrue,
    reason: 'The displayed label «$text» has matching EN and RU catalog copy',
  );
}

Map<String, Object?> _readArb(String language) =>
    (jsonDecode(File('l10n/app_$language.arb').readAsStringSync()) as Map)
        .cast<String, Object?>();

/// Render real edges instead of pending invitations on the same People surface.
Future<void> openForwardHistory(
  WidgetTester tester,
  Profile viewer,
  Map<String, Object?> fields,
  Future<void> Function() check,
) => _openForwards(
  tester,
  const Locale('en'),
  viewer,
  (_) => check(),
  fields: fields,
);

Future<void> _openForwards(
  WidgetTester tester,
  Locale locale,
  Profile viewer,
  FutureOr<void> Function(Future<void> Function() settle) check, {
  bool authorOwnsForwards = false,
  String requestId = _requestId,
  String? forwardResponse,
  bool withPersonPanels = false,
  List<Object?>? confirmations,
  String? copyInviteCode,
  Map<String, Object?> fields = const {},
}) async {
  final server = _requestServer(
    viewer,
    fields: fields,
    authorOwnsForwards: authorOwnsForwards,
    requestId: requestId,
    isAuthor: viewer.id == _author.id || forwardResponse != null,
    withPersonPanels: withPersonPanels,
  );
  final fixtureClient = server.client;
  var replays = 0;
  final client =
      forwardResponse == null && confirmations == null && copyInviteCode == null
      ? fixtureClient
      : MockClient((request) async {
          if (request.url.path.endsWith('/graphql')) {
            final operation = jsonDecode(request.body);
            if (copyInviteCode != null &&
                operation is Map &&
                operation['operationName'] == 'PhantomInviteEnsure') {
              expect(operation['variables'], {'id': 'PH000000000001'});
              return http.Response(
                jsonEncode({
                  'data': {
                    '__typename': 'mutation_root',
                    'phantomInviteEnsure': copyInviteCode,
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (confirmations != null &&
                operation is Map &&
                operation['operationName'] == 'ConfirmOfferedRequestForward') {
              confirmations.add(operation['variables']);
              return http.Response(
                jsonEncode({
                  'data': {
                    '__typename': 'mutation_root',
                    'beaconForward': {
                      '__typename': 'v2_ForwardDeliveryResult',
                      'batchId': 'FB000000000001',
                      'deliveredRecipientIds': ['U000000000004'],
                      'availabilitySkippedRecipientIds': <String>[],
                      'alreadyForwardedRecipientIds': <String>[],
                      'blockedSkippedRecipientIds': <String>[],
                    },
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (forwardResponse != null &&
                operation is Map &&
                operation['operationName'] == 'ForwardReasonsFetch') {
              expect(request.url.path, '/api/v2/graphql');
              expect(operation['variables'], {
                'beaconId': requestId,
                'includePlaceholders': true,
              });
              replays++;
              return http.Response(
                forwardResponse,
                200,
                headers: {
                  'content-type': 'application/json; charset=utf-8',
                },
              );
            }
          }
          return fixtureClient.post(
            request.url,
            headers: request.headers,
            body: request.bodyBytes,
          );
        });
  await http.runWithClient(() async {
    final remote = RemoteApiService(
      const Env(),
      const WebSocketClientRealtimeSocketFactory(),
    );
    await remote.setSessionAuth();
    final realtime = buildTestRealtimeSync();
    final wired = buildWiredBeaconViewCase(remote, realtime);
    if (withPersonPanels) {
      final field = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: viewer.id,
        realtime: realtime.case_,
      ).store;
      GetIt.I.pushNewScope(
        init: (scope) {
          scope
            ..registerSingleton<ConstellationFieldStoreCase>(field)
            ..registerSingleton<ForwardCase>(
              buildTestForwardCase(wired.forwards),
            );
          if (copyInviteCode != null) {
            scope.registerSingleton<PhantomRepositoryPort>(
              PhantomRepository(remote),
            );
          }
        },
      );
    }
    final effects = FakeUiEffectPort();
    final screen = ScreenCubit(effects);
    final profile = _ProfileCubit(viewer);
    final cubit = BeaconViewCubit(
      id: requestId,
      myProfile: viewer,
      beaconViewCase: wired.viewCase,
      effects: effects,
    );
    const tick = Duration(milliseconds: 10);
    Future<void> settle() => server.drain(
      wait: () async {
        await Future<void>.delayed(tick);
        await tester.pump(tick);
      },
    );
    try {
      await settle();
      expect(cubit.state.loadError, isNull, reason: server.describe());
      expect(cubit.state.beacon.id, requestId);
      expect(cubit.state.beacon.title, 'Fix the bike');
      expect(cubit.state.firstLoadDone, isTrue, reason: server.describe());
      if (viewer.id == _sender.id) {
        expect(cubit.state.forwardsLoaded, isFalse);
      }
      await tester.pumpPeopleTagsWidget(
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
                BlocProvider<BeaconViewCubit>.value(value: cubit),
              ],
              child: Scaffold(
                body: BlocBuilder<BeaconViewCubit, BeaconViewState>(
                  bloc: cubit,
                  builder: (_, state) => BeaconPeopleSurface(
                    beaconViewCubit: cubit,
                    beaconState: state,
                    focusUserId: null,
                    peopleTabAttentionActive: false,
                    postBuddingEnabled: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle();
      final header = peopleSectionHeader(lookupL10n(locale).labelForwards);
      expect(header, findsOneWidget);
      if (viewer.id == _sender.id) {
        expect(cubit.state.helpOffers, isEmpty);
        expect(_rowName(locale), findsNWidgets(2));
        expect(peopleSectionCount(tester, header), 2);
      }
      expect(tester.takeException(), isNull);
      expect(cubit.state.forwardsLoaded, isTrue, reason: server.describe());
      expect(
        server.calls
            .expand((call) => call.operationNames)
            .where((operation) => operation == 'ForwardEdgesFetch'),
        hasLength(1),
        reason: server.describe(),
      );
      if (forwardResponse != null) expect(replays, 1);
      await check(settle);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      server.answerPending();
      await cubit.close();
      await screen.close();
      await profile.close();
      if (withPersonPanels) await GetIt.I.popScope();
      await realtime.port.dispose();
      await remote.close();
    }
  }, () => client);
}

GraphqlRoundTripServer _requestServer(
  Profile viewer, {
  required Map<String, Object?> fields,
  required bool authorOwnsForwards,
  required String requestId,
  required bool isAuthor,
  required bool withPersonPanels,
}) {
  final now = DateTime.now().toUtc();
  final people = [
    ('PH000000000001', 'Аня', 'pending'),
    ('PH000000000002', 'Вася', 'lapsed'),
    ('PH000000000003', 'Даша', 'offered'),
  ];
  return GraphqlRoundTripServer(
    viewerId: viewer.id,
    overrides: (type, field, _) => switch ((type, field)) {
      ('query_root', _) when fields.containsKey(field) => fields[field],
      ('beacon', 'id') || ('v2_BeaconDisplayStatus', 'beaconId') => requestId,
      ('beacon', 'title') => 'Fix the bike',
      ('beacon', 'kind') ||
      ('beacon', 'status') ||
      ('beacon', 'forward_policy') => 0,
      ('beacon', 'access_level') => isAuthor ? 0 : 1,
      ('beacon', 'access_reasons') => isAuthor ? 1 : 4,
      ('beacon', 'can_read_content') ||
      ('beacon', 'can_read_involvement') ||
      ('beacon', 'can_read_admitted_helpers') ||
      ('beacon', 'is_discoverable') => true,
      ('user', 'id') => isAuthor ? viewer.id : _author.id,
      ('user', 'display_name') => _author.displayName,
      ('user', 'image') => null,
      ('query_root', 'helpOffersWithCoordination') => [],
      ('query_root', 'myHelpOffer') => null,
      // Proposed read seam for the pending-forward rows in plan §7. The
      // response deliberately keeps senderId on both rows across sessions
      // so a client that renders everything cannot pass the privacy check.
      ('query_root', 'constellationField') when withPersonPanels =>
        constellationFieldWire(
          now: now,
          viewerId: viewer.id,
          phantoms: [
            for (final (id, name, state) in people)
              // The Field only returns active entries. An offered forward
              // can still refer to the entry after it has been linked.
              if (state != 'offered')
                constellationPhantomWire(id, name, now: now),
          ],
        )['constellationField'],
      ('query_root', 'beaconPendingForwards') when withPersonPanels => [
        for (final (index, (id, name, state)) in people.indexed)
          {
            '__typename': 'v2_PendingForward',
            'id': state == 'offered' ? _offerId : _pendingForwards[index]['id'],
            'beaconId': requestId,
            'senderId': viewer.id,
            'phantomId': id,
            'displayName': name,
            'state': state,
            'mergeId': state == 'offered' ? _mergeId : null,
          },
        for (final (id, phantomId, name, state) in _otherSenderForwards)
          {
            '__typename': 'v2_PendingForward',
            'id': id,
            'beaconId': requestId,
            'senderId': _sender.id,
            'phantomId': phantomId,
            'displayName': name,
            'state': state,
            'mergeId': null,
          },
      ],
      ('query_root', 'beaconPendingForwards') when authorOwnsForwards => [
        for (final row in _pendingForwards)
          {
            ...row,
            'senderId': _author.id,
            'displayName': row['state'] == 'lapsed' ? 'Vasya' : 'Anya',
            'mergeId': null,
          },
      ],
      ('query_root', 'beaconPendingForwards') ||
      ('v2_ConstellationField', 'pendingForwards') => _pendingForwards,
      _ => GraphqlRoundTripServer.auto,
    },
  );
}

final _pendingForwards = [
  for (final (id, phantomId, state) in [
    ('PF000000000001', 'PH000000000001', 'pending'),
    ('PF000000000002', 'PH000000000002', 'lapsed'),
  ])
    {
      '__typename': 'v2_PendingForward',
      'id': id,
      'beaconId': _requestId,
      'senderId': _sender.id,
      'phantomId': phantomId,
      'displayName': 'Vasya',
      'state': state,
    },
];

class _ProfileCubit extends Cubit<ProfileState> implements ProfileCubit {
  _ProfileCubit(Profile viewer) : super(ProfileState(profile: viewer));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
