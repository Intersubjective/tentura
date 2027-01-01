import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/dashboard/calendar/calendar_days.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';

import '../fixtures/field_viewer_session.dart';
import 'dashboard_fixture.dart';
import 'event_queue_journey.dart';

void main() {
  _queueWrites();
  for (final compact in [true, false]) {
    testWidgets(
      'Retry marks only the Requests present when Mark all was tapped '
      '(${compact ? 'phone, RU' : 'desktop, EN'})',
      (tester) async {
        final (
          markAll,
          saveError,
          retry,
          first,
          second,
          duringSave,
          afterError,
        ) = compact
            ? (
                'Отметить всё прочитанным',
                'Не удалось сохранить отметки',
                'Повторить',
                'Нужны грабли',
                'Нужна лопата',
                'Нужна пила',
                'Нужна лестница',
              )
            : (
                'Mark all as read',
                'Could not save read marks',
                'Retry',
                'Need a rake',
                'Need a shovel',
                'Need a saw',
                'Need a ladder',
              );
        final store = _DelayedFirstWriteFailure();
        addTearDown(store.releaseFailure);
        var arrivals = 0;
        final session = FieldViewerSession(
          tester,
          overview: true,
          dashboardReadStore: store,
          fieldResponse: () {
            final response = dashboardWire(
              viewerId: 'a',
              authorId: 'peer',
              capped: false,
            );
            final field =
                response['constellationField'] as Map<String, dynamic>;
            final template =
                (field['requests'] as List<Map<String, Object?>>).single;
            field['loadedAt'] = dashboardMonday
                .add(Duration(minutes: arrivals))
                .toUtc()
                .toIso8601String();
            field['requests'] = [
              if (arrivals >= 2)
                {...template, 'id': 'req-after', 'title': afterError},
              if (arrivals >= 1)
                {...template, 'id': 'req-during', 'title': duringSave},
              {...template, 'title': first},
              {...template, 'id': 'req-b', 'title': second},
            ];
            return response;
          },
        );
        Finder newsTitle(String title) => find.descendant(
          of: find.byType(DashboardNews),
          matching: find.textContaining(title, findRichText: true),
        );
        await session.run(() async {
          expect(newsTitle(first).hitTestable(), findsOneWidget);
          expect(newsTitle(second).hitTestable(), findsOneWidget);
          await tester.tap(find.byTooltip(markAll).hitTestable());
          await session.pump();
          expect(find.byType(DashboardNews), findsNothing);

          arrivals = 1;
          await session.refreshField();
          expect(newsTitle(duringSave).hitTestable(), findsOneWidget);
          expect(newsTitle(first), findsNothing);
          expect(newsTitle(second), findsNothing);

          store.releaseFailure();
          await session.pump();
          expect(find.text(saveError).hitTestable(), findsOneWidget);
          expect(newsTitle(first).hitTestable(), findsOneWidget);
          expect(newsTitle(second).hitTestable(), findsOneWidget);

          arrivals = 2;
          await session.refreshField();
          expect(newsTitle(afterError).hitTestable(), findsOneWidget);
          expect(find.text(retry).hitTestable(), findsOneWidget);
          await tester.tap(find.text(retry).hitTestable());
          await session.pump();

          expect(tester.takeException(), isNull);
          expect(find.text(saveError), findsNothing);
          expect(newsTitle(first), findsNothing);
          expect(newsTitle(second), findsNothing);
          expect(
            [
              for (final title in [duringSave, afterError])
                if (newsTitle(title).hitTestable().evaluate().isNotEmpty) title,
            ],
            [duringSave, afterError],
            reason: 'Retry must not remove Requests that arrived after the tap',
          );
          expect(await store.read('a'), {'req-a', 'req-b'});
        }, compact: compact);
      },
    );
  }
}

class _DelayedFirstWriteFailure extends DashboardMemoryStore {
  final _failure = Completer<void>();
  bool _firstWrite = true;

  void releaseFailure() {
    if (!_failure.isCompleted) _failure.complete();
  }

  @override
  Future<void> update(
    String viewerId,
    Set<String> ids, {
    required bool read,
  }) async {
    if (_firstWrite) {
      _firstWrite = false;
      await _failure.future;
      throw StateError('not saved');
    }
    await super.update(viewerId, ids, read: read);
  }
}

void _queueWrites() {
  for (final fail in [false, true]) {
    queueTest(
      'Mark all hides an unloaded Request immediately and ${fail ? 'rolls back before retrying the frozen selection' : 'undo restores both pages'}',
      (field, peer) async {
        const first = ['Сад', 'Сарай', 'Книги'];
        await field.tapQueue(find.text('12'));
        field.preview(151, 149, first);
        expectMarkers(true);
        expect(peer.cursors, isEmpty);
        final frozen = peer.lastSelection;
        peer.rejectWrite = fail;
        final gate = peer.holdWrite = Completer<void>();
        await field.tapQueue(markQueue);
        expect(peer.commands, [readAll]);
        expect(argument(peer.writes.single, 'selection'), frozen);
        expect(eventsPanel, findsNothing);
        final pending = field.dashboard.state;
        final pendingCounts = newBadge.evaluate().length;
        final pendingChip = find.text('Новое').evaluate().length;
        final pendingDots = find
            .descendant(
              of: find.byType(CalendarDays),
              matching: find.byType(TenturaUnreadDot),
            )
            .evaluate()
            .length;
        gate.complete();
        await field.app.settle();
        if (!fail) {
          field.preview(0, 0, []);
          await field.tapQueue(undoButton);
          expect(peer.commands, [readAll, undoRead]);
        }
        field.preview(151, 149, first);
        expectMarkers(true);
        if (fail) {
          expect(find.text('Не удалось сохранить отметки'), findsOneWidget);
          peer.rejectWrite = false;
          peer.rows.insert(0, dashboardEvent('late', title: 'Рассада'));
          field.server.parts['requests'] = [
            onMonday('late', 'Рассада'),
            onMonday('last', 'Теплица'),
          ];
          await field.refreshQueue();
          field.preview(152, 150, ['Рассада', 'Сад', 'Сарай']);
          await field.tapQueue(find.text('Повторить'));
          expect(peer.commands, [readAll, readAll]);
          expect(argument(peer.writes.last, 'selection'), frozen);
          field.preview(1, 1, ['Рассада']);
          expect(undoButton, findsOneWidget);
        }
        expect(
          [
            pending.totalUnread,
            pending.newCount,
            pendingCounts,
            pendingChip,
            pendingDots,
          ],
          [0, 0, 0, 0, 0],
          reason:
              'The entire server selection, including the off-page card and day, must disappear before acknowledgement',
        );
      },
      rows: [
        ...mixedEvents(),
        for (var i = 5; i < 150; i++) dashboardEvent('item-$i'),
        dashboardEvent('last', title: 'Теплица'),
      ],
      requests: [onMonday('last', 'Теплица')],
    );
  }

  queueTest(
    'a delayed rejection restores only the first dismissal while the next queued read holds its place',
    (field, peer) async {
      field.preview(5, 3, ['Сад', 'Сарай', 'Книги']);
      final gate = peer.holdWrite = Completer<void>();
      peer.rejectWrite = true;
      await field.dismiss(0);
      field.preview(4, 2, ['Сарай', 'Книги', 'Деревья']);
      expect(peer.commands, [readOne]);
      peer.rejectWrite = false;
      await field.dismiss(0);
      expect(peer.commands, [readOne]);
      expect(argument(peer.writes.single, 'eventKey'), peer.rows.first['key']);
      final optimistic = field.dashboard.state;
      expect(
        find.descendant(of: eventsPanel, matching: find.text('3')),
        findsOneWidget,
      );
      expect(find.text('Новых: 2'), findsOneWidget);
      final second = peer.holdWrite = Completer<void>();
      final visible = field.tester
          .widgetList<Text>(
            find.descendant(of: eventRows, matching: find.byType(Text)),
          )
          .map((text) => text.data ?? text.textSpan?.toPlainText())
          .where(peer.rows.map((row) => row['title']).toSet().contains)
          .toList();
      gate.complete();
      await field.app.settle();
      expect(peer.commands, [readOne, readOne]);
      expect(argument(peer.writes.last, 'eventKey'), peer.rows[1]['key']);
      field.preview(4, 3, ['Сад', 'Книги', 'Деревья']);
      second.complete();
      await field.app.settle();
      field.preview(4, 3, ['Сад', 'Книги', 'Деревья']);
      expect(optimistic.totalUnread, 3);
      expect(optimistic.newCount, 2);
      expect(visible, ['Книги', 'Деревья', 'Инструменты']);
    },
    rows: mixedEvents(),
    pageSize: 4,
  );

  queueTest(
    'Retry of a failed transition dismissal keeps the exact key and refills the preview while pending',
    (field, peer) async {
      peer.rejectWrite = true;
      await field.dismiss(1);
      field.preview(5, 3, ['Сад', 'Сарай', 'Книги']);
      expect(find.text('Не удалось сохранить отметки'), findsOneWidget);
      peer.rejectWrite = false;
      final gate = peer.holdWrite = Completer<void>();
      await field.tapQueue(find.text('Повторить'));
      field.preview(4, 3, ['Сад', 'Книги', 'Деревья']);
      expect(peer.commands, [readOne, readOne]);
      expect(
        peer.writes.map((w) => argument(w, 'eventKey')),
        everyElement(peer.rows[1]['key']),
      );
      final loaded = field.dashboard.state.news.map((e) => e.title).toList();
      gate.complete();
      await field.app.settle();
      expect(undoButton.hitTestable(), findsOneWidget);
      await field.tapQueue(undoButton);
      field.preview(5, 3, ['Сад', 'Сарай', 'Книги']);
      expect(loaded, ['Сад', 'Книги', 'Деревья', 'Инструменты']);
    },
    rows: mixedEvents(),
    pageSize: 4,
  );
}
