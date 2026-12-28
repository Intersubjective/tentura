@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';

import 'package:auto_route/auto_route.dart';
import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/accordion_expansion.dart';

import '../../support/graphql_round_trip_server.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_screen_harness.dart';
import 'request_open_round_trips_support.dart';
import 'people_section_finders.dart';

const _requestId = 'B000000000042';
const _author = Profile(id: 'U000000000001', displayName: 'Alex');
const _sender = Profile(id: 'U000000000002', displayName: 'Robin');
const _recipients = [
  _sender,
  Profile(id: 'U000000000003', displayName: 'Sam'),
  Profile(id: 'U000000000004', displayName: 'Kim'),
  Profile(id: 'U000000000005', displayName: 'Jo'),
  Profile(id: 'U000000000006', displayName: 'Lee'),
];
const _pendingName = 'Avery';
const _lapsedName = 'Blair';
const _english = Locale('en');
const _timeout = Timeout(Duration(seconds: 45));
const _title = 'Fix the bike';

void main() {
  testWidgets('a delivered forward shows the linked account on each fresh open', (
    tester,
  ) async {
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    final linkedForward = _LinkedPlaceholderForwardWire();
    await usePhoneSurface(tester);

    await tester.runAsync(() async {
      await BlurHash.loadShader();
      final names = ContactNameStore()
        ..set(linkedForward.account.id, linkedForward.savedName);
      final services = GetIt.I
        ..pushNewScope()
        ..registerSingleton<ContactNameStore>(
          names,
          dispose: (store) => store.dispose(),
        );
      try {
        Future<void> open(Future<void> Function(_RequestPage) check) =>
            _openRequest(
              tester,
              locale: locale,
              viewer: _author,
              placeholderSender: _author,
              linkedForward: linkedForward,
              check: check,
            );

        await open((page) async {
          await page.readForwards(
            inspect: (fold) async {
              Finder inFold(Finder finder) =>
                  find.descendant(of: fold, matching: finder);
              expect(
                inFold(find.text(l10n.placeholderForwardOffered)),
                findsOneWidget,
              );
              expect(
                inFold(find.text(linkedForward.account.displayName)),
                findsOneWidget,
              );
              expect(inFold(find.byType(UnifiedForwardRow)), findsNothing);
              final send = inFold(find.text(l10n.linkedPersonForwardNow));
              expect(send, findsOneWidget);
              await page.tapPeopleAction(send);
              await page.settle();
            },
          );
        });
        expect(linkedForward.delivered, isTrue);

        final snapshots =
            <({int rows, int? headingCount, _LinkedForwardRowCopy visible})>[];
        for (var openNumber = 0; openNumber < 2; openNumber++) {
          await open((page) async {
            late final _LinkedForwardRowCopy visible;
            final forwards = await page.readForwards(
              inspect: (fold) {
                final rows = find.descendant(
                  of: fold,
                  matching: find.byType(UnifiedForwardRow),
                );
                int textCount(Finder parent, Pattern copy) => find
                    .descendant(
                      of: parent,
                      matching: find.textContaining(copy, findRichText: true),
                    )
                    .evaluate()
                    .length;
                visible = (
                  accountNames: textCount(
                    rows,
                    linkedForward.account.displayName,
                  ),
                  oldNames: textCount(
                    fold,
                    RegExp('QA-FX 1365 Mlink|kiwi1365 mlink'),
                  ),
                  avatars: find
                      .descendant(
                        of: rows,
                        matching: find.byWidgetPredicate(
                          (widget) =>
                              widget is TenturaAvatar &&
                              widget.profile.id == linkedForward.account.id &&
                              widget.profile.image?.id ==
                                  linkedForward.avatarId,
                        ),
                      )
                      .evaluate()
                      .length,
                  unread: textCount(rows, l10n.forwardStatusNotYetSeen),
                  offers: textCount(fold, l10n.placeholderForwardOffered),
                );
              },
            );
            snapshots.add((
              rows: forwards.rowCount,
              headingCount: forwards.headerCount,
              visible: visible,
            ));
          });
        }

        expect(
          snapshots,
          List.filled(2, (
            rows: 1,
            headingCount: 1,
            visible: (
              accountNames: 1,
              oldNames: 0,
              avatars: 1,
              unread: 1,
              offers: 0,
            ),
          )),
          reason:
              'Delivery replaces the linked placeholder offer with a single account row on each fresh open',
        );
      } finally {
        await services.popScope();
      }
    });
  }, timeout: _timeout);

  for (final (status, description) in [
    (BeaconStatus.open, 'with pending and lapsed sends'),
    (BeaconStatus.closed, 'after the Request is closed'),
  ]) {
    testWidgets('Forwards counts all seven rows $description', (tester) async {
      await usePhoneSurface(tester);
      await tester.runAsync(() async {
        await _openRequest(
          tester,
          locale: _english,
          viewer: _author,
          status: status,
          recipients: _recipients,
          placeholderSender: _author,
          includeLapsed: true,
          check: (page) async {
            final snapshot = await page.readForwards();
            expect(snapshot.liveRows, 5);
            expect(
              snapshot.placeholderRows,
              unorderedEquals([
                (
                  'Avery (not on Tentura yet)',
                  status == BeaconStatus.closed ? 'Lapsed' : 'Pending',
                ),
                ('Blair (not on Tentura yet)', 'Lapsed'),
              ]),
            );
            expect(snapshot.headerCount, snapshot.rowCount);
            expect(snapshot.heading, 'Forwards');
            expect(snapshot.headerCount, 7);
          },
        );
      });
    }, timeout: _timeout);
  }

  testWidgets(
    'the author sees the admitted sender’s named placeholder as a pending forward',
    (tester) async {
      await usePhoneSurface(tester);
      await tester.runAsync(() async {
        await _openRequest(
          tester,
          locale: _english,
          viewer: _author,
          placeholderSender: _sender,
          check: (page) async {
            final read = await page.readForwards();
            expect(read.placeholderRows, [
              ('Avery (not on Tentura yet)', 'Pending'),
            ]);
            expect(read.liveRows, 1);
            expect(read.headerCount, read.rowCount);
            expect(read.heading, 'Forwards');
            expect(read.headerCount, 2);
          },
        );
      });
    },
    timeout: _timeout,
  );

  testWidgets(
    'each viewer’s Forwards header counts the rows in their own list',
    (tester) async {
      await usePhoneSurface(tester);
      await tester.runAsync(() async {
        final reads = <String, _VisibleForwards>{};
        for (final (role, viewer) in [
          ('author', _author),
          ('sender', _sender),
        ]) {
          await _openRequest(
            tester,
            locale: _english,
            viewer: viewer,
            recipients: _recipients.take(3).toList(),
            placeholderSender: _sender,
            includeLapsed: true,
            includeAuthorLapsed: true,
            check: (page) async => reads[role] = await page.readForwards(),
          );
        }
        // The same reply can yield different lists. Only the author sees the
        // edges to Sam and Kim and the placeholder forward the author sent.
        expect(reads['author']!.liveRows, 3);
        expect(reads['sender']!.liveRows, 1);
        expect(
          reads.map((role, read) => MapEntry(role, read.headerCount)),
          reads.map((role, read) => MapEntry(role, read.rowCount)),
          reason: 'Each number counts that viewer’s rendered rows',
        );
        expect(
          reads['author']!.placeholderRows,
          unorderedEquals([
            ('Avery (not on Tentura yet)', 'Pending'),
            ('Blair (not on Tentura yet)', 'Lapsed'),
            ('Casey (not on Tentura yet)', 'Lapsed'),
          ]),
        );
        expect(
          reads['sender']!.placeholderRows,
          unorderedEquals([
            ('Avery (not on Tentura yet)', 'Pending'),
            ('Blair (not on Tentura yet)', 'Lapsed'),
          ]),
        );
      });
    },
    timeout: _timeout,
  );

  for (final (locale, header) in [
    (_english, 'Forwards'),
    (const Locale('ru'), 'Пересылки'),
  ]) {
    for (final (role, viewer) in [
      ('author', _author),
      ('admitted sender', _sender),
    ]) {
      testWidgets(
        'the $role sees the same forward count in Overview and People in ${locale.languageCode}',
        (tester) async {
          await usePhoneSurface(tester);
          final l10n = lookupL10n(locale);
          await tester.runAsync(() async {
            await _openRequest(
              tester,
              locale: locale,
              viewer: viewer,
              placeholderSender: viewer,
              check: (page) async {
                page.expectOverviewAndPeopleTabs();
                final overviewCounts = await page.overviewForwardCounts();
                final snapshot = await page.readForwards();
                expect(snapshot.heading, header);
                expect(snapshot.headerCount, 2);
                expect(snapshot.liveRows, 1);
                expect(snapshot.placeholderRows, [
                  (
                    l10n.placeholderForwardName(_pendingName),
                    l10n.placeholderForwardPending,
                  ),
                ]);
                expect(snapshot.headerCount, snapshot.rowCount);
                expect(
                  overviewCounts,
                  [snapshot.headerCount],
                  reason:
                      'Opening Overview shows the same localized count as $header',
                );
              },
            );
          });
        },
        timeout: _timeout,
      );
    }
  }
}

typedef _LinkedForwardRowCopy = ({
  int accountNames,
  int oldNames,
  int avatars,
  int unread,
  int offers,
});

typedef _VisibleForwards = ({
  String heading,
  int? headerCount,
  int liveRows,
  List<(String, String)> placeholderRows,
});

extension on _VisibleForwards {
  int get rowCount => liveRows + placeholderRows.length;
}

class _RequestPage {
  _RequestPage(this.tester, this.locale, this.server, this.cubit);

  final WidgetTester tester;
  final Locale locale;
  final GraphqlRoundTripServer server;
  final BeaconViewCubit cubit;

  Finder get _overviewTab => find.byKey(TestIds.key(TestIds.beaconTabNow));
  Finder get _peopleTab => find.byKey(TestIds.key(TestIds.beaconTabPeople));

  void expectOverviewAndPeopleTabs() {
    // At this width the tab row can show the icons alone.
    expect(_overviewTab.hitTestable(), findsOneWidget);
    expect(_peopleTab.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  Future<List<int>> overviewForwardCounts() async {
    final overview = find.byType(BeaconNowSurface);
    expect(overview, findsOneWidget);
    final russian = locale.languageCode == 'ru';
    final englishForward = RegExp(r'^Forwarded to \d+ (?:person|people)$');
    final russianForward = RegExp(r'^Отправлено \d+ (?:человеку|людям)$');
    final number = RegExp(r'\b\d+\b');
    Finder inOverview(RegExp pattern) => find.descendant(
      of: overview,
      matching: find.textContaining(pattern, findRichText: true),
    );
    final labels = inOverview(russian ? russianForward : englishForward);
    await tester.scrollUntilVisible(
      labels,
      100,
      scrollable: find.descendant(
        of: overview,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
          description: 'vertical Overview scrollable',
        ),
      ),
    );
    await settle();
    if (russian) {
      expect(
        inOverview(englishForward),
        findsNothing,
        reason: 'Russian Overview has no English forward label',
      );
    }
    return [
      for (final element in labels.evaluate())
        for (final match in number.allMatches(_label(element.widget)))
          int.parse(match.group(0)!),
    ];
  }

  Future<_VisibleForwards> readForwards({
    FutureOr<void> Function(Finder fold)? inspect,
  }) async {
    expect(_peopleTab, findsOneWidget);
    await tester.tap(_peopleTab);
    await settle();
    final surface = find.byType(BeaconPeopleSurface);
    expect(surface, findsOneWidget);

    final l10n = lookupL10n(locale);
    final heading = find.descendant(
      of: surface,
      matching: peopleSectionHeader(l10n.labelForwards),
    );
    expect(heading, findsOneWidget);
    expect(cubit.state.forwardsLoaded, isTrue, reason: server.describe());
    final label = find.descendant(
      of: heading,
      matching: find.text(l10n.labelForwards),
    );
    expect(label, findsOneWidget);
    final headingText = _label(tester.widget(label));
    final headerCount = peopleSectionCount(tester, heading);
    final fold = find.ancestor(
      of: heading,
      matching: find.byType(AccordionExpansionTile),
    );
    expect(fold, findsOneWidget);
    final showAll = find.descendant(
      of: fold,
      matching: find.text(l10n.requestShowAll),
    );
    if (headerCount != null && headerCount > 5) {
      expect(showAll, findsOneWidget);
      await tapPeopleAction(showAll);
      await settle();
    } else {
      expect(showAll, findsNothing);
    }
    await inspect?.call(fold);
    final liveRows = find
        .descendant(
          of: fold,
          matching: find.byType(UnifiedForwardRow),
        )
        .evaluate()
        .length;
    final placeholderLabels = find.descendant(
      of: fold,
      matching: find.textContaining(
        RegExp('${RegExp.escape(l10n.placeholderForwardName(''))}\$'),
      ),
    );
    final placeholderRows = <(String, String)>[];
    for (final element in placeholderLabels.evaluate()) {
      final label = find.byElementPredicate(
        (candidate) => candidate == element,
      );
      final visibleLabel = _label(element.widget);
      final row = find.ancestor(of: label, matching: find.byType(Column)).first;
      final status = find.descendant(
        of: row,
        matching: find.textContaining(
          RegExp(
            '^(?:${RegExp.escape(l10n.placeholderForwardPending)}|'
            '${RegExp.escape(l10n.placeholderForwardLapsed)})\$',
          ),
        ),
      );
      expect(
        status,
        findsOneWidget,
        reason: 'Status displayed for $visibleLabel',
      );
      placeholderRows.add((visibleLabel, _label(tester.widget(status))));
    }
    expect(tester.takeException(), isNull);
    return (
      heading: headingText,
      headerCount: headerCount,
      liveRows: liveRows,
      placeholderRows: placeholderRows,
    );
  }

  Future<void> tapPeopleAction(Finder action) async {
    await tester.ensureVisible(action);
    // Nested scrolling lays out the new position before hit testing.
    await tester.pump();
    final target = action.hitTestable();
    expect(target, findsOneWidget);
    await tester.tap(target);
  }

  Future<void> settle() => server.drain(
    wait: () async {
      const tick = Duration(milliseconds: 10);
      await Future<void>.delayed(tick);
      await tester.pump(tick);
    },
  );
}

String _label(Widget widget) => switch (widget) {
  Text(:final data, :final textSpan) => data ?? textSpan!.toPlainText(),
  RichText(:final text) => text.toPlainText(),
  _ => throw StateError('Expected visible text, got ${widget.runtimeType}'),
};

Future<void> _openRequest(
  WidgetTester tester, {
  required Locale locale,
  required Profile viewer,
  required Profile placeholderSender,
  required Future<void> Function(_RequestPage) check,
  BeaconStatus status = BeaconStatus.open,
  List<Profile> recipients = const [_sender],
  bool includeLapsed = false,
  bool includeAuthorLapsed = false,
  _LinkedPlaceholderForwardWire? linkedForward,
}) async {
  final isAuthor = viewer == _author;
  final server = GraphqlRoundTripServer(
    viewerId: viewer.id,
    overrides: (type, field, _) => switch ((type, field)) {
      ('beacon', 'id') || ('v2_BeaconDisplayStatus', 'beaconId') => _requestId,
      ('beacon', 'title') => _title,
      ('query_root', 'beaconDisplayStatuses') => GraphqlRoundTripServer.oneRow,
      ('beacon', 'kind') || ('beacon', 'forward_policy') => 0,
      ('beacon', 'status') ||
      ('v2_BeaconDisplayStatus', 'status') => status.smallintValue,
      ('beacon', 'access_level') =>
        (isAuthor ? BeaconAccessLevel.author : BeaconAccessLevel.member).value,
      ('beacon', 'access_reasons') =>
        (isAuthor ? BeaconAccessReason.author : BeaconAccessReason.admitted)
            .bit,
      ('beacon', 'can_read_content') ||
      ('beacon', 'can_read_involvement') ||
      ('beacon', 'can_read_admitted_helpers') ||
      ('beacon', 'is_discoverable') => true,
      ('user', 'id') => _author.id,
      ('user', 'display_name') => _author.displayName,
      ('user', 'image') => null,
      ('query_root', 'beacon_forward_edge') when linkedForward != null =>
        linkedForward.deliveredEdges,
      ('query_root', 'beacon_forward_edge') => [
        for (final (index, recipient) in recipients.indexed)
          {
            '__typename': 'beacon_forward_edge',
            'id': 'F00000000000$index',
            'beacon_id': _requestId,
            'created_at': '2026-10-20T12:00:00Z',
            'note': '',
            'recipient_rejected': false,
            'recipient_rejection_message': '',
            'sender': _user(_author),
            'recipient': _user(recipient),
          },
      ],
      ('query_root', 'beaconPendingForwards') when linkedForward != null =>
        linkedForward.offers,
      ('query_root', 'beaconPendingForwards') => [
        _placeholder(
          1,
          placeholderSender,
          _pendingName,
          status == BeaconStatus.closed ? 'lapsed' : 'pending',
        ),
        if (includeLapsed)
          _placeholder(2, placeholderSender, _lapsedName, 'lapsed'),
        if (includeAuthorLapsed) _placeholder(3, _author, 'Casey', 'lapsed'),
      ],
      _ => GraphqlRoundTripServer.auto,
    },
  );

  final serverClient = server.client;
  final client = linkedForward == null
      ? serverClient
      : MockClient((request) async {
          if (request.url.path.endsWith('/graphql')) {
            final operation = jsonDecode(request.body);
            if (operation is Map &&
                operation['operationName'] == 'ConfirmOfferedRequestForward') {
              return linkedForward.confirm(operation['variables']);
            }
          }
          return serverClient.post(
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
    if (linkedForward != null) {
      GetIt.I.registerSingleton<ForwardCase>(
        buildTestForwardCase(wired.forwards),
      );
    }
    final cubit = BeaconViewCubit(
      id: _requestId,
      myProfile: viewer,
      beaconViewCase: wired.viewCase,
      effects: FakeUiEffectPort(),
    );
    final host = beaconViewHarnessHost(beaconId: _requestId);
    final page = _RequestPage(tester, locale, server, cubit);
    try {
      await page.settle();
      expect(cubit.state.firstLoadDone, isTrue, reason: server.describe());
      expect(cubit.state.loadError, isNull, reason: server.describe());
      expect(cubit.state.beacon.title, _title);
      expect(cubit.state.beacon.status, status);
      expect(
        cubit.state.beacon.accessLevel,
        isAuthor ? BeaconAccessLevel.author : BeaconAccessLevel.member,
      );
      await registerBeaconViewHarnessGetIt(profile: viewer);
      await tester.pumpPeopleTagsWidget(
        StackRouterScope(
          controller: BeaconViewHarnessRouter(),
          stateHash: 0,
          child: MaterialApp(
            theme: TenturaTheme.light(),
            locale: locale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: BeaconViewResizableMediaQuery(
              size: kPhoneSurface,
              child: buildBeaconViewHarnessWidget(
                beaconState: cubit.state,
                beaconViewCubit: cubit,
                threadsState: beaconViewHarnessThreadsState(
                  authorId: _author.id,
                ),
                host: host,
              ),
            ),
          ),
        ),
      );
      await page.settle();
      await check(page);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await unregisterBeaconViewHarnessGetIt();
      if (linkedForward != null) await GetIt.I.unregister<ForwardCase>();
      server.answerPending();
      await host.close();
      await cubit.close();
      await wired.forwards.dispose();
      await wired.beacons.dispose();
      await realtime.port.dispose();
      await remote.close();
      client.close();
      if (!identical(client, serverClient)) serverClient.close();
    }
  }, () => client);
}

// Once confirmed, the API exposes delivery through the forward edge. Its
// pending-forwards query only returns pending, offered and lapsed rows.
class _LinkedPlaceholderForwardWire {
  final account = const Profile(id: 'U000000000007', displayName: 'JuPU');
  final avatarId = 'IM00000000007';
  final savedName = 'QA-FX 1365 Mlink';
  static const _offerId = 'PF00000000007';
  static const _mergeId = 'PM00000000007';
  bool delivered = false;

  List<Map<String, Object?>> get offers => [
    if (!delivered)
      {
        ..._placeholder(7, _author, account.displayName, 'offered'),
        'id': _offerId,
        'mergeId': _mergeId,
        'isAccount': true,
      },
  ];

  List<Map<String, Object?>> get deliveredEdges => [
    if (delivered)
      {
        '__typename': 'beacon_forward_edge',
        'id': 'F000000000007',
        'beacon_id': _requestId,
        'created_at': '2026-10-20T12:00:00Z',
        'note': '',
        'recipient_rejected': false,
        'recipient_rejection_message': '',
        'recipient_read_at': null,
        'sender': _user(_author),
        'recipient': {
          ..._user(account),
          'image': {
            '__typename': 'image',
            'id': avatarId,
            'author_id': account.id,
            'hash': 'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
            'width': 64,
            'height': 64,
            'created_at': '2026-10-19T12:00:00Z',
          },
        },
      },
  ];

  http.Response confirm(Object? variables) {
    expect(delivered, isFalse);
    expect(variables, {
      'beaconId': _requestId,
      'recipientIds': <String>[],
      'offerId': _offerId,
      'mergeId': _mergeId,
    });
    delivered = true;
    return http.Response(
      jsonEncode({
        'data': {
          '__typename': 'mutation_root',
          'beaconForward': {
            '__typename': 'v2_ForwardDeliveryResult',
            'batchId': 'FB00000000007',
            'deliveredRecipientIds': [account.id],
            'availabilitySkippedRecipientIds': <String>[],
            'alreadyForwardedRecipientIds': <String>[],
            'blockedSkippedRecipientIds': <String>[],
          },
        },
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

Map<String, Object?> _user(Profile profile) => {
  '__typename': 'user',
  'id': profile.id,
  'display_name': profile.displayName,
  'description': '',
};

Map<String, Object?> _placeholder(
  int index,
  Profile sender,
  String name,
  String state,
) => {
  '__typename': 'v2_PendingForward',
  'id': 'PF00000000000$index',
  'beaconId': _requestId,
  'phantomId': 'PH00000000000$index',
  'senderId': sender.id,
  'displayName': name,
  'state': state,
  'mergeId': null,
};
