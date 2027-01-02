import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/features/constellation/domain/use_case/field_dashboard_case.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';
import 'package:tentura/features/constellation/ui/dashboard/dashboard_actions.dart';
import 'package:tentura/features/constellation/ui/dashboard/field_overview.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';

import '../../../support/fake_app_navigator.dart';
import '../../../support/field_journey.dart';
import '../../../support/field_search_wire.dart';
import '../../../support/statement_app_harness.dart';
import 'dashboard_fixture.dart';
import 'dashboard_server_fixture.dart';

const _instant = '2028-09-10T12:15:12.987654Z';
final _closed = dashboardEvent('barn', type: 'closure', at: _instant);
final _enough = dashboardEvent('shed', type: 'enoughHelp', at: _instant);
final _orchard = dashboardEvent('orchard');

Finder _inNews(String text) => find.descendant(
  of: find.byType(DashboardNews),
  matching: find.text(text, findRichText: true),
);

Future<bool> _finish(StatementApp app, Future<bool> action) async {
  bool? result;
  unawaited(action.then((value) => result = value));
  await app.until('dashboard action finishes', () => result != null);
  return result!;
}

void main() {
  group('Server-backed dashboard', () {
    fieldTest(
      'Overview shows old joinable Requests and only the server’s unread events and badges',
      (field) async {
        final dashboard = field.tester
            .element(find.byType(FieldOverview))
            .read<FieldDashboardCubit>();
        final state = dashboard.state;
        expect(state.news.map((e) => e.id), [
          'orchard:newRequest',
          _closed['key'],
          _enough['key'],
          'tools:newRequest',
        ]);
        expect(state.news.map((e) => e.type), [
          DashboardEventType.created,
          DashboardEventType.closure,
          DashboardEventType.enoughHelp,
          DashboardEventType.created,
        ]);
        expect(
          state.all.where((e) => e.isNew).map((e) => e.id),
          unorderedEquals(['orchard', 'tools']),
        );
        expect(state.newCount, 2);
        expect(_inNews('4'), findsOneWidget);
        expect(_inNews('Собрать яблоки orchard'), findsOneWidget);
        expect(_inNews('Собрать яблоки barn'), findsOneWidget);
        expect(_inNews('Собрать яблоки shed'), findsOneWidget);
        expect(field.tester.takeException(), isNull);
      },
      before: (app) {
        useDashboardMondayClock();
        app.peer.answer('dashboardEvents', (request) {
          final displayed =
              argument(request, 'displayedRequestIds') as List? ?? const [];
          return snapshot([
            _orchard,
            _closed,
            _enough,
            dashboardEvent('tools'),
          ], badges: ['orchard', 'tools'].where(displayed.contains).toList());
        });
      },
      arrange: (server) {
        server.parts = {
          'requestsCapped': false,
          'requests': [
            fieldRequest('orchard', 'Собрать яблоки orchard'),
            fieldRequest('tools', 'Собрать яблоки tools', status: 7),
            fieldRequest('shed', 'Собрать яблоки shed', status: 8),
            fieldRequest('seen', 'Уже прочитано'),
            {
              ...fieldRequest('mine', 'Мой запрос', author: accountA),
              'isMine': true,
            },
            {
              ...fieldRequest('joined', 'Участвую'),
              'viewerIsRoomParticipant': true,
            },
            {
              ...fieldRequest('offered', 'Предложение'),
              'viewerHasActiveHelpOffer': true,
            },
          ],
        };
      },
      startInOverview: true,
      locale: const Locale('ru'),
      window: smallPhone,
    );

    statementTest(
      'event mapping keeps UTC microseconds and independent keys for the same Request',
      (tester, app) async {
        final rows = [
          _orchard,
          _closed,
          dashboardEvent(
            'barn',
            type: 'enoughHelp',
            at: '2028-09-10T12:15:12.987653Z',
          ),
        ];
        app.peer
          ..surroundings['constellationFieldEvents'] = {
            '__typename': 'v2_ConstellationFieldEvents',
            'events': <WireRow>[],
            'capped': false,
          }
          ..surroundings['dashboardEvents'] = snapshot(rows);
        final traffic = DashboardTraffic(app);
        final dashboard = GetIt.I<FieldDashboardCase>();
        final events = await app.valueOf(
          () async => (await dashboard.fetchEvents()).events,
        );
        if (events is! List<ConstellationFieldEvent<ImageEntity>>) {
          fail('Missing dashboard events');
        }
        expect(events.map((e) => e.key), rows.map((row) => row['key']));
        for (final (i, event) in events.indexed) {
          final row = rows[i];
          expect(event.occurredAt.isUtc, isTrue);
          expect(event.occurredAt.toIso8601String(), row['occurredAt']);
          expect(event.type.name, row['type']);
          expect(event.beaconId, row['beaconId']);
          expect(event.authorId, alex.id);
          expect(event.authorName, alex.displayName);
          expect(event.title, row['title']);
        }
        traffic.expectDirect(viewer: accountA.id);
      },
    );

    const cursor = 'after+/150:opaque';
    final cursors = <Object?>[];
    fieldTest(
      'All events continues the capped selection without losing totals or an off-page badge',
      (field) async {
        final cubit = field.tester
            .element(find.byType(FieldOverview))
            .read<FieldDashboardCubit>();
        expect(_inNews('151'), findsOneWidget);
        expect(cubit.state.newCount, 149);
        expect(cubit.state.all.single.isNew, isTrue);
        await field.tester.ensureVisible(_inNews('All'));
        await field.app.settle();
        await field.tester.tap(_inNews('All'));
        await field.app.settle();
        final list = find.descendant(
          of: find.byType(DashboardNews),
          matching: find.byType(Scrollable),
        );
        final scroll = field.tester.state<ScrollableState>(list.first).position;
        for (var i = 0; i < 5 && cubit.state.news.length < 151; i++) {
          scroll.jumpTo(scroll.maxScrollExtent);
          await field.app.settle();
        }
        expect(cursors, contains(cursor));
        expect(cubit.state.news.map((e) => e.id), [
          'first:newRequest',
          _closed['key'],
          _enough['key'],
          for (var i = 0; i < 147; i++) 'item-$i:newRequest',
          'orchard:newRequest',
        ]);
        expect(cubit.state.eventCount, '151');
        expect(cubit.state.newCount, 149);
      },
      before: (app) {
        useDashboardMondayClock();
        cursors.clear();
        app.peer.answer('dashboardEvents', (request) {
          final after = argument(request, 'continuation');
          cursors.add(after);
          if (after != null && after != cursor) throw const PeerRejection(1002);
          final displayed =
              argument(request, 'displayedRequestIds') as List? ?? const [];
          return snapshot(
            after == null
                ? [
                    dashboardEvent('first'),
                    _closed,
                    _enough,
                    for (var i = 0; i < 147; i++) dashboardEvent('item-$i'),
                  ]
                : [_orchard],
            total: 151,
            open: 149,
            badges: [if (displayed.contains('orchard')) 'orchard'],
            continuation: after == null ? cursor : null,
          );
        });
      },
      arrange: (server) => server.parts = {
        'requestsCapped': true,
        'requests': [fieldRequest('orchard', 'Собрать яблоки orchard')],
      },
      startInOverview: true,
    );

    statementTest(
      'an empty refresh removes revoked or no longer joinable events without hiding Field entries',
      (tester, app) async {
        final traffic = DashboardTraffic(app);
        app.peer.surroundings['dashboardEvents'] = snapshot(
          [_orchard, _closed],
          badges: ['orchard'],
        );
        await withDashboard(app, (cubit) async {
          expect(cubit.state.news, isNotEmpty);
          app.peer.surroundings['dashboardEvents'] = snapshot(
            [],
            scope: 'refreshed',
          );
          cubit.replaceField(
            dashboardField(requests: [dashboardRequest('orchard', status: 8)]),
          );
          await app.settle();
          expect(cubit.state.ready, isTrue);
          expect(cubit.state.news, isEmpty);
          expect(cubit.state.all.single.isNew, isFalse);
          expect(cubit.state.newCount, 0);
          expect(cubit.state.eventCount, '0');
          traffic.expectDirect(viewer: accountA.id);
        });
      },
    );

    statementTest(
      'an offline snapshot never flashes every Field Request as unread and a later refresh recovers',
      (tester, app) async {
        final traffic = DashboardTraffic(app);
        app.peer.answer(
          'dashboardEvents',
          (_) => throw http.ClientException('offline'),
        );
        final field = dashboardField(
          requests: [dashboardRequest('orchard'), dashboardRequest('read')],
        );
        final emitted = <FieldDashboard>[];
        await withDashboard(
          app,
          (cubit) async {
            expect(cubit.state.news, isEmpty);
            expect(emitted.expand((state) => state.news), isEmpty);
            expect(
              emitted.expand((state) => state.all).where((e) => e.isNew),
              isEmpty,
            );
            expect(cubit.state.newCount, 0);
            expect(cubit.state.all.where((e) => e.isNew), isEmpty);
            traffic.expectDirect(viewer: accountA.id);
            app.peer.surroundings['dashboardEvents'] = snapshot(
              [_orchard],
              badges: ['orchard'],
            );
            cubit.replaceField(
              field.copyWith(
                loadedAt: dashboardMonday.add(const Duration(minutes: 1)),
              ),
            );
            await app.settle();
            expect(cubit.state.news.map((e) => e.id), ['orchard:newRequest']);
            expect(cubit.state.newCount, 1);
          },
          field: field,
          observe: emitted.add,
        );
      },
    );

    for (final all in [false, true]) {
      statementTest(
        'Undo during a failed ${all ? 'batch' : 'dismissal'} never reverts the previous receipt',
        (tester, app) async {
          final traffic = DashboardTraffic(app);
          app.peer
            ..surroundings['dashboardEvents'] = snapshot([_orchard, _closed])
            ..answer('dashboardEventRead', (_) {
              app.peer.surroundings['dashboardEvents'] = snapshot([_closed]);
              return readResult('first', 1);
            })
            ..answer('dashboardReadUndo', (_) => readResult('wrong', 2));
          await withDashboard(app, (cubit) async {
            expect(
              await _finish(app, cubit.markRead('orchard:newRequest')),
              isTrue,
            );
            final failure = Completer<WireRow>();
            app.peer.answer(
              all ? 'dashboardEventsReadAll' : 'dashboardEventRead',
              (_) => failure.future,
            );
            final pending = all
                ? cubit.markAll()
                : cubit.markRead(cubit.state.news.single.id);
            await app.until(
              'the second mark is pending',
              () => traffic.writes.length == 2,
            );
            final undo = cubit.undo();
            failure.completeError(http.ClientException('offline'));
            expect(await _finish(app, pending), isFalse);
            expect(await _finish(app, undo), isFalse);
            expect(
              traffic.writes.map((c) => c.field.name.value),
              isNot(contains('dashboardReadUndo')),
            );
            expect(cubit.state.canUndo, isFalse);
            expect(cubit.state.news.single.id, _closed['key']);
          });
        },
      );
    }

    for (final all in [false, true]) {
      statementTest(
        '${all ? 'Mark all uses the frozen selection' : 'Dismiss uses the exact publication key'} and Undo sends the returned receipt',
        (tester, app) async {
          final traffic = DashboardTraffic(app);
          final command = all ? 'dashboardEventsReadAll' : 'dashboardEventRead';
          var read = false;
          const receipt = 'server-only:receipt+/64';
          app.peer
            ..answer('dashboardEvents', (_) {
              return snapshot(
                [
                  if (!read) _orchard,
                  if (!read || !all) _closed,
                ],
                badges: [if (!read) 'orchard'],
                scope: read ? 'after' : selection,
              );
            })
            ..answer(command, (_) {
              read = true;
              return readResult(receipt, 64);
            })
            ..answer('dashboardReadUndo', (_) {
              read = false;
              return readResult('undo-receipt', 65);
            });
          await withDashboard(app, (cubit) async {
            final batch = cubit.state.news;
            expect(batch, isNotEmpty);
            expect(
              await _finish(
                app,
                all
                    ? cubit.markAll(batch: batch)
                    : cubit.markRead(batch.first.id),
              ),
              isTrue,
            );
            expect(traffic.writes.map((c) => c.field.name.value), [command]);
            expect(
              argument(traffic.writes.single, all ? 'selection' : 'eventKey'),
              all ? selection : 'orchard:newRequest',
            );
            expect(cubit.state.news.map((e) => e.id), [
              if (!all) _closed['key'],
            ]);
            expect(cubit.state.canUndo, isTrue);
            expect(await _finish(app, cubit.undo()), isTrue);
            traffic.expectCommands([command, 'dashboardReadUndo']);
            expect(argument(traffic.writes.last, 'receipt'), receipt);
            expect(cubit.state.news.map((e) => e.id), [
              'orchard:newRequest',
              _closed['key'],
            ]);
            traffic.expectDirect(viewer: accountA.id);
          });
        },
      );
    }

    statementTest(
      'dismissing a transition leaves the other event on the same Request unread',
      (tester, app) async {
        final traffic = DashboardTraffic(app);
        final earlier = dashboardEvent(
          'barn',
          type: 'enoughHelp',
          at: '2028-09-10T12:15:12.987653Z',
        );
        app.peer
          ..surroundings['dashboardEvents'] = snapshot([_closed, earlier])
          ..answer('dashboardEventRead', (request) {
            if (argument(request, 'eventKey') != earlier['key']) {
              throw const PeerRejection(1001);
            }
            app.peer.surroundings['dashboardEvents'] = snapshot([_closed]);
            return readResult('transition-receipt', 8);
          });
        await withDashboard(app, (cubit) async {
          expect(cubit.state.news.map((e) => e.id), [
            _closed['key'],
            earlier['key'],
          ]);
          expect(
            await _finish(app, cubit.markRead(cubit.state.news.last.id)),
            isTrue,
          );
          traffic.expectCommands(['dashboardEventRead']);
          expect(argument(traffic.writes.single, 'eventKey'), earlier['key']);
          expect(cubit.state.news.single.id, _closed['key']);
          expect(cubit.state.newCount, 0);
          expect(cubit.state.eventCount, '1');
        });
      },
    );

    statementTest(
      'opening a Request sends its destination and the current selection to V2',
      (tester, app) async {
        final traffic = DashboardTraffic(app);
        app.peer
          ..surroundings['dashboardEvents'] = snapshot(
            [_orchard],
            badges: ['orchard'],
          )
          ..surroundings['dashboardRequestOpen'] = readResult(
            'open-receipt',
            35,
          );
        await withDashboard(app, (cubit) async {
          final nav = FakeAppNavigator();
          final get = GetIt.I
            ..pushNewScope()
            ..registerSingleton<AppNavigator>(nav);
          try {
            DashboardActions(cubit).open(cubit.state.all.single);
            await app.settle();
            expect(nav.named('openBeacon').single.args['id'], 'orchard');
            traffic.expectCommands(['dashboardRequestOpen']);
            expect(argument(traffic.writes.single, 'beaconId'), 'orchard');
            expect(argument(traffic.writes.single, 'selection'), selection);
            traffic.expectDirect(viewer: accountA.id);
          } finally {
            await get.popScope();
          }
        });
      },
    );

    statementTest(
      'a failed read is not saved locally as a success and can be retried',
      (tester, app) async {
        final traffic = DashboardTraffic(app);
        app.peer
          ..surroundings['dashboardEvents'] = snapshot(
            [_orchard],
            badges: ['orchard'],
          )
          ..answer(
            'dashboardEventRead',
            (_) => throw http.ClientException('offline'),
          );
        await withDashboard(app, (cubit) async {
          final key = cubit.state.news.single.id;
          expect(await _finish(app, cubit.markRead(key)), isFalse);
          expect(cubit.state.news.single.id, 'orchard:newRequest');
          expect(cubit.state.all.single.isNew, isTrue);
          expect(cubit.state.canUndo, isFalse);
          app.peer.answer('dashboardEventRead', (_) {
            app.peer.surroundings['dashboardEvents'] = snapshot([]);
            return readResult('confirmed', 2);
          });
          expect(await _finish(app, cubit.markRead(key)), isTrue);
          expect(cubit.state.news, isEmpty);
          expect(traffic.writes.length, greaterThanOrEqualTo(2));
          expect(
            traffic.writes.map((c) => argument(c, 'eventKey')),
            everyElement('orchard:newRequest'),
          );
        });
      },
    );
  });
}
