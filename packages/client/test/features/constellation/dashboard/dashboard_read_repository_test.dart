import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/data/database/database.dart'
    show Database, InsertMode, Value;
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/constellation/domain/port/dashboard_read_port.dart';
import 'package:tentura/features/constellation/data/repository/dashboard_read_repository.dart';

import '../../../support/statement_app_harness.dart';
import 'dashboard_fixture.dart';
import 'dashboard_server_fixture.dart';

void main() {
  statementTest(
    'independent readers share per-account marks without replacing unrelated IDs',
    (tester, app) async {
      final a = DashboardReadRepository(GetIt.I<RemoteApiService>());
      final b = DashboardReadRepository(GetIt.I<RemoteApiService>());
      final marks = <String, Set<String>>{};
      app.peer
        ..answer('dashboardEvents', (request) {
          return snapshot([
            for (final id in ['x', 'y', 'z'])
              if (!(marks[request.account] ?? {}).contains('$id:newRequest'))
                dashboardEvent(id),
          ]);
        })
        ..answer('dashboardEventRead', (request) {
          final key = argument(request, 'eventKey');
          if (key is! String) throw const PeerRejection(1001);
          marks.putIfAbsent(request.account, () => {}).add(key);
          return readResult(key, 1);
        })
        ..answer('dashboardReadUndo', (request) {
          marks[request.account]?.remove(argument(request, 'receipt'));
          return readResult('undo', 2);
        });
      await app.valueOf(() async {
        final writes = await Future.wait([
          a.apply(accountA.id, const ReadEvent('x:newRequest'), 'x'),
          a.apply(accountA.id, const ReadEvent('y:newRequest'), 'y'),
          b.apply(accountA.id, const ReadEvent('z:newRequest'), 'z'),
        ]);
        return a.apply(
          accountA.id,
          UndoDashboardRead(writes.first.receipt),
          'undo',
        );
      });
      final unreadA = await app.valueOf(
        () async => (await b.fetch(
          viewerId: accountA.id,
          displayed: const [],
        )).events.map((e) => e.beaconId).toList(),
      );
      expect(unreadA, ['x']);
      await app.switchTo(accountB);
      final unreadB = await app.valueOf(() async {
        await b.apply(accountB.id, const ReadEvent('x:newRequest'), 'x');
        return (await a.fetch(
          viewerId: accountB.id,
          displayed: const [],
        )).events.map((e) => e.beaconId).toList();
      });
      expect(unreadB, ['y', 'z']);
    },
  );

  group('Server-backed dashboard', () {
    statementTest(
      'legacy publications and transitions neither mask server news nor generate imports',
      (tester, app) async {
        final db = GetIt.I<Database>();
        final key = 'constellation:dashboard:read:v1:${accountA.id}';
        final closure = dashboardEvent(
          'barn',
          type: 'closure',
          at: '2028-09-10T00:00:00.123456Z',
        );
        final enough = dashboardEvent(
          'shed',
          type: 'enoughHelp',
          at: '2028-09-10T00:00:00.987654Z',
        );
        // More than two pages of old IDs, including both transition kinds.
        final legacy = jsonEncode([
          'orchard',
          closure['key'],
          enough['key'],
          for (var i = 0; i < 350; i++) 'old-$i',
        ]);
        await app.valueOf(
          () => db.managers.settings.create(
            (o) => o(key: key, valueText: Value(legacy)),
            mode: InsertMode.insertOrReplace,
          ),
        );
        final traffic = DashboardTraffic(app);
        app.peer.surroundings['dashboardEvents'] = snapshot(
          [
            dashboardEvent('orchard'),
            closure,
            enough,
          ],
          badges: ['orchard'],
        );
        // 'remote' was read on another device. Only 'orchard' is marked
        // locally; the two sources disagree in both directions.
        final field = dashboardField(
          requests: [dashboardRequest('orchard'), dashboardRequest('remote')],
        );
        await withDashboard(app, (cubit) async {
          expect(cubit.state.news.map((e) => e.id), [
            'orchard:newRequest',
            closure['key'],
            enough['key'],
          ]);
          expect(cubit.state.all.where((e) => e.isNew).map((e) => e.id), [
            'orchard',
          ]);
          traffic.expectDirect(viewer: accountA.id);
          expect(traffic.writes, isEmpty);
          app.peer.surroundings['dashboardEvents'] = snapshot(
            [],
            scope: 'read-elsewhere',
          );
          cubit.replaceField(
            field.copyWith(
              loadedAt: dashboardMonday.add(const Duration(hours: 1)),
            ),
          );
          await app.settle();
          expect(cubit.state.news, isEmpty);
          expect(traffic.writes, isEmpty);
        }, field: field);
      },
    );

    statementTest(
      'a fresh session observes another device’s undo without a local read record',
      (tester, app) async {
        final traffic = DashboardTraffic(app);
        final unread = snapshot(
          [dashboardEvent('orchard')],
          badges: ['orchard'],
        );
        app.peer
          ..surroundings['dashboardEvents'] = unread
          ..answer('dashboardEventRead', (_) {
            app.peer.surroundings['dashboardEvents'] = snapshot(
              [],
              scope: 'seen',
            );
            return readResult('account-receipt', 18);
          });
        await withDashboard(app, (cubit) async {
          final done = cubit.markRead(cubit.state.news.single.id);
          await app.settle();
          expect(await done, isTrue);
          expect(cubit.state.news, isEmpty);
        });
        final row = await app.valueOf(
          () => GetIt.I<Database>().managers.settings
              .filter(
                (f) => f.key.equals(
                  'constellation:dashboard:read:v1:${accountA.id}',
                ),
              )
              .getSingleOrNull(),
        );
        expect(
          row,
          isNull,
          reason: 'dashboard reads do not create device marks',
        );
        traffic.expectCommands(['dashboardEventRead']);
        await withDashboard(app, (cubit) async {
          expect(cubit.state.ready, isTrue);
          expect(cubit.state.news, isEmpty);
        });
        app.peer.surroundings['dashboardEvents'] = unread;
        await withDashboard(app, (cubit) async {
          expect(cubit.state.news.single.id, 'orchard:newRequest');
          expect(cubit.state.all.single.isNew, isTrue);
        });
        traffic.expectDirect(viewer: accountA.id);
      },
    );

    statementTest(
      'a snapshot completed after account switch cannot surface the former viewer’s events',
      (tester, app) async {
        final pending = Completer<WireRow>();
        final traffic = DashboardTraffic(app);
        app.peer.answer('dashboardEvents', (request) async {
          if (request.account == accountA.id) return pending.future;
          return snapshot(
            [dashboardEvent('orchard', title: 'For Boris')],
            badges: ['orchard'],
            scope: 'B',
          );
        });
        try {
          await withDashboard(app, (old) async {
            expect(traffic.calls.map((c) => c.account), contains(accountA.id));
            await app.switchTo(accountB);
            await withDashboard(app, (current) async {
              expect(
                traffic.calls.map((c) => c.account),
                contains(accountB.id),
              );
              expect(current.state.news.single.title, 'For Boris');
              pending.complete(
                snapshot([
                  dashboardEvent('private', title: 'Only Vera'),
                ], scope: 'A'),
              );
              await app.settle();
              expect(
                old.state.news.map((e) => e.beaconId),
                isNot(contains('private')),
              );
              expect(current.state.news.map((e) => e.title), ['For Boris']);
              expect(current.state.all.single.isNew, isTrue);
              expect(traffic.writes, isEmpty);
            }, viewer: accountB.id);
          });
        } finally {
          if (!pending.isCompleted) pending.complete(snapshot([]));
        }
      },
    );

    statementTest(
      'a late read receipt cannot undo another account’s mark for the same event',
      (tester, app) async {
        final pending = Completer<WireRow>();
        final traffic = DashboardTraffic(app);
        var readByB = false;
        app.peer
          ..answer('dashboardEvents', (request) {
            return snapshot(
              [if (!readByB) dashboardEvent('orchard')],
              badges: [if (!readByB) 'orchard'],
              scope: request.account,
            );
          })
          ..answer('dashboardEventRead', (request) async {
            if (request.account == accountA.id) return pending.future;
            readByB = true;
            return readResult('B-only', 4);
          })
          ..answer('dashboardReadUndo', (request) {
            if (request.account != accountB.id ||
                argument(request, 'receipt') != 'B-only') {
              throw const PeerRejection(1002);
            }
            readByB = false;
            return readResult('B-undo', 5);
          });
        try {
          await withDashboard(app, (old) async {
            final first = old.markRead(old.state.news.single.id);
            await app.settle();
            expect(traffic.writes.map((c) => c.account), [accountA.id]);
            await app.switchTo(accountB);
            await withDashboard(app, (current) async {
              final second = current.markRead(current.state.news.single.id);
              await app.settle();
              pending.complete(readResult('A-only', 97));
              await app.settle();
              await first;
              expect(await second, isTrue);
              expect(current.state.news, isEmpty);
              expect(current.state.canUndo, isTrue);
              final undo = current.undo();
              await app.settle();
              expect(await undo, isTrue);
              expect(traffic.writes.map((c) => c.account), [
                accountA.id,
                accountB.id,
                accountB.id,
              ]);
              expect(argument(traffic.writes.last, 'receipt'), 'B-only');
              expect(current.state.news.single.id, 'orchard:newRequest');
            }, viewer: accountB.id);
          });
        } finally {
          if (!pending.isCompleted) pending.complete(readResult('unused', 0));
        }
      },
    );
  });
}
